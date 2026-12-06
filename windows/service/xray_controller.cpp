// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "xray_controller.h"
#include "process_job.h"
#include "tun_probe.h"
#include "pipe_io.h"
#include <aclapi.h>
#include <bcrypt.h>
#include <shlobj.h>
#include <array>
#include <initializer_list>
#include <string>
#include <vector>
#ifdef MOONROAD_LIVE_SMOKE
#include "profile_wire.h"
#include <wincrypt.h>
#endif

namespace moonroad {
namespace {
// Reviewed lock values from tools/core.lock.json. Never read expected hashes
// from the installed core directory or from IPC.
constexpr char kXraySha256[] = "1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185";
constexpr char kWintunSha256[] = "e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce";
static_assert(sizeof(kXraySha256) == 65 && sizeof(kWintunSha256) == 65);
#ifdef MOONROAD_SERVICE_CANDIDATE
constexpr wchar_t kTestDir[] = L"\\MoonRoad-System\\Service";
constexpr wchar_t kServiceFile[] = L"MoonRoad.Service.exe";
#elif defined(MOONROAD_LIVE_SMOKE)
constexpr wchar_t kTestDir[] = L"\\MoonRoad-WS05c3c2-Test";
constexpr wchar_t kServiceFile[] = L"MoonRoad.Service.LiveSmoke.exe";
#elif defined(MOONROAD_CORE_SMOKE)
constexpr wchar_t kTestDir[] = L"\\MoonRoad-WS05c3c1-Test";
constexpr wchar_t kServiceFile[] = L"MoonRoad.Service.CoreConfigSmoke.exe";
#else
constexpr wchar_t kTestDir[] = L"\\MoonRoad-WS05c2c-Test";
constexpr wchar_t kServiceFile[] = L"MoonRoad.Service.CrashSmoke.exe";
#endif

bool IsSid(PSID sid, WELL_KNOWN_SID_TYPE type) {
  BYTE expected[SECURITY_MAX_SID_SIZE]{};
  DWORD size = sizeof(expected);
  return sid && IsValidSid(sid) && CreateWellKnownSid(type, nullptr, expected, &size) && EqualSid(sid, expected);
}

bool IsSystemAccount() {
  HANDLE raw = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &raw)) return false;
  Handle token(raw);
  DWORD size = 0;
  GetTokenInformation(token.get(), TokenUser, nullptr, 0, &size);
  if (!size) return false;
  std::vector<BYTE> buffer(size);
  if (!GetTokenInformation(token.get(), TokenUser, buffer.data(), size, &size)) return false;
  return IsSid(reinterpret_cast<TOKEN_USER*>(buffer.data())->User.Sid, WinLocalSystemSid);
}

// Strict test-directory ACL: only SYSTEM and Administrators may modify it.
// Reject all other ACEs and owners, including a
// non-elevated user's owner SID (owner could otherwise change the DACL).
bool SafeAcl(HANDLE file, bool shared_container = false) {
  PSID owner = nullptr;
  PACL dacl = nullptr;
  PSECURITY_DESCRIPTOR sd = nullptr;
  const DWORD error = GetSecurityInfo(file, SE_FILE_OBJECT,
      OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
      &owner, nullptr, &dacl, nullptr, &sd);
  if (error != ERROR_SUCCESS) return false;
  bool ok = (IsSid(owner, WinLocalSystemSid) || IsSid(owner, WinBuiltinAdministratorsSid)) &&
      dacl && IsValidAcl(dacl);
  if (ok) {
    for (DWORD i = 0; i < dacl->AceCount; ++i) {
      void* raw = nullptr;
      if (!GetAce(dacl, i, &raw)) { ok = false; break; }
      const auto* header = static_cast<const ACE_HEADER*>(raw);
      if (header->AceType != ACCESS_ALLOWED_ACE_TYPE) { ok = false; break; }
      auto* ace = static_cast<ACCESS_ALLOWED_ACE*>(raw);
      PSID sid = &ace->SidStart;
      if (IsSid(sid, WinLocalSystemSid) || IsSid(sid, WinBuiltinAdministratorsSid)) continue;
      if (shared_container && IsSid(sid, WinBuiltinUsersSid) &&
          (ace->Mask & ~static_cast<DWORD>(0x1200a9)) == 0 &&
          (header->AceFlags & (OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE | INHERIT_ONLY_ACE)) == 0) continue;
      ok = false; break;
    }
  }
  if (sd) LocalFree(sd);
  return ok;
}

bool SafeObject(HANDLE file, bool directory, bool check_acl) {
  BY_HANDLE_FILE_INFORMATION info{};
  return GetFileInformationByHandle(file, &info) &&
      !(info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) &&
      ((info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) == directory &&
      (directory || info.nNumberOfLinks == 1) && (!check_acl || SafeAcl(file));
}

// Handles deny delete/rename for directories, and both writes and deletion for
// binaries. The protected ACL prevents insertion of untrusted dependencies.
HANDLE OpenDirectory(const std::wstring& path) {
  return CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES | READ_CONTROL,
      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
      FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
}
HANDLE OpenBinary(const std::wstring& path) {
  return CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
      OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
}

// Only administrator-provisioned files may exist in the executable directories.
bool ExactEntries(const std::wstring& directory,
                  std::initializer_list<const wchar_t*> expected) {
  WIN32_FIND_DATAW data{};
  HANDLE find = FindFirstFileW((directory + L"\\*").c_str(), &data);
  if (find == INVALID_HANDLE_VALUE) return expected.size() == 0 && GetLastError() == ERROR_FILE_NOT_FOUND;
  size_t count = 0;
  bool ok = true;
  do {
    const std::wstring name = data.cFileName;
    if (name == L"." || name == L"..") continue;
    bool known = false;
    for (const auto* entry : expected) {
      if (name == entry) { known = true; break; }
    }
    if (!known || (data.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
      ok = false; break;
    }
    ++count;
  } while (FindNextFileW(find, &data));
  if (ok && GetLastError() != ERROR_NO_MORE_FILES) ok = false;
  FindClose(find);
  return ok && count == expected.size();
}

struct HashContext {
  BCRYPT_ALG_HANDLE algorithm = nullptr;
  BCRYPT_HASH_HANDLE hash = nullptr;
  ~HashContext() {
    if (hash) BCryptDestroyHash(hash);
    if (algorithm) BCryptCloseAlgorithmProvider(algorithm, 0);
  }
};

DWORD VerifyHash(HANDLE file, const char* expected) {
  LARGE_INTEGER size{};
  if (!GetFileSizeEx(file, &size)) return GetLastError();
  if (size.QuadPart <= 0 || size.QuadPart > 128LL * 1024 * 1024) return ERROR_INVALID_DATA;
  HashContext ctx;
  if (BCryptOpenAlgorithmProvider(&ctx.algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0) < 0)
    return ERROR_INVALID_DATA;
  // Windows 7+ can allocate the hash object internally.
  if (BCryptCreateHash(ctx.algorithm, &ctx.hash, nullptr, 0, nullptr, 0, 0) < 0)
    return ERROR_INVALID_DATA;
  std::array<BYTE, 65536> buffer{};
  DWORD count = 0;
  LONGLONG total = 0;
  for (;;) {
    if (!ReadFile(file, buffer.data(), static_cast<DWORD>(buffer.size()), &count, nullptr))
      return GetLastError();
    if (!count) break;
    total += count;
    if (total > size.QuadPart || BCryptHashData(ctx.hash, buffer.data(), count, 0) < 0)
      return ERROR_INVALID_DATA;
  }
  if (total != size.QuadPart) return ERROR_INVALID_DATA;
  std::array<BYTE, 32> digest{};
  if (BCryptFinishHash(ctx.hash, digest.data(), static_cast<ULONG>(digest.size()), 0) < 0)
    return ERROR_INVALID_DATA;
  constexpr char hex[] = "0123456789abcdef";
  for (size_t i = 0; i < digest.size(); ++i) {
    if (expected[i * 2] != hex[digest[i] >> 4] || expected[i * 2 + 1] != hex[digest[i] & 15])
      return ERROR_CRC;
  }
  return ERROR_SUCCESS;
}
}  // namespace

#ifdef MOONROAD_LIVE_SMOKE
DWORD StartLiveProfile(ProcessJob& job, HANDLE stop, std::string_view requested, ConnectionRoutePlan& plan) {
  if (!stop || WaitForSingleObject(stop, 0) != WAIT_TIMEOUT) return ERROR_OPERATION_ABORTED;
#elif defined(MOONROAD_CORE_SMOKE)
DWORD VerifyAndTestProfile(std::string_view config, HANDLE stop) {
  if (!stop || WaitForSingleObject(stop, 0) != WAIT_TIMEOUT) return ERROR_OPERATION_ABORTED;
#else
DWORD VerifyAndTestXray() {
#endif
  if (!IsSystemAccount()) return ERROR_ACCESS_DENIED;
  wchar_t program_files[MAX_PATH]{};
  if (FAILED(SHGetFolderPathW(nullptr, CSIDL_PROGRAM_FILES, nullptr, SHGFP_TYPE_CURRENT, program_files)))
    return ERROR_PATH_NOT_FOUND;
  const std::wstring root = std::wstring(program_files) + kTestDir;
  const std::wstring expected_exe = root + L"\\" + kServiceFile;
  wchar_t module[32768]{};
  const DWORD count = GetModuleFileNameW(nullptr, module, static_cast<DWORD>(sizeof(module) / sizeof(module[0])));
  if (!count || count >= sizeof(module) / sizeof(module[0]) ||
      CompareStringOrdinal(module, -1, expected_exe.c_str(), -1, TRUE) != CSTR_EQUAL)
    return ERROR_ACCESS_DENIED;
  Handle parent(OpenDirectory(program_files));
  if (!parent.valid() || !SafeObject(parent.get(), true, false)) return ERROR_ACCESS_DENIED;
#ifdef MOONROAD_SERVICE_CANDIDATE
  Handle system_root(OpenDirectory(std::wstring(program_files) + L"\\MoonRoad-System"));
  if (!system_root.valid() || !SafeObject(system_root.get(), true, false) || !SafeAcl(system_root.get(), true)) return ERROR_ACCESS_DENIED;
#endif
  Handle directory(OpenDirectory(root));
  if (!directory.valid() || !SafeObject(directory.get(), true, true)) return ERROR_ACCESS_DENIED;
  Handle service(OpenBinary(expected_exe));
  if (!service.valid() || !SafeObject(service.get(), false, true)) return ERROR_ACCESS_DENIED;
  const std::wstring core = root + L"\\core";
  Handle core_dir(OpenDirectory(core));
  if (!core_dir.valid() || !SafeObject(core_dir.get(), true, true)) return ERROR_ACCESS_DENIED;
  const std::wstring temp = root + L"\\temp";
  Handle temp_dir(OpenDirectory(temp));
  if (!temp_dir.valid() || !SafeObject(temp_dir.get(), true, true)) return ERROR_ACCESS_DENIED;
#ifdef MOONROAD_SERVICE_CANDIDATE
  if (requested.empty() || !ExactEntries(root, {kServiceFile, L"core", L"temp"}) ||
#elif defined(MOONROAD_LIVE_SMOKE)
  const bool legacy_layout = ExactEntries(root, {kServiceFile, L"core", L"temp", L"profile.bin"});
  if ((!legacy_layout && (requested.empty() || !ExactEntries(root, {kServiceFile, L"core", L"temp"}))) ||
#elif defined(MOONROAD_CORE_SMOKE)
  if (!ExactEntries(root, {kServiceFile, L"core", L"temp"}) ||
#else
  if (!ExactEntries(root, {kServiceFile, L"core", L"temp", L"tun-probe.log", L"crash-state.log"}) ||
#endif
      !ExactEntries(core, {L"xray.exe", L"wintun.dll"}) || !ExactEntries(temp, {})) return ERROR_INVALID_DATA;
#ifndef MOONROAD_CORE_SMOKE
  {
    Handle log(OpenBinary(root + L"\\tun-probe.log"));
    if (!log.valid() || !SafeObject(log.get(), false, true)) return ERROR_ACCESS_DENIED;
  } // Protected root and file ACLs prevent ordinary-user replacement.
  {
    Handle log(OpenBinary(root + L"\\crash-state.log"));
    if (!log.valid() || !SafeObject(log.get(), false, true)) return ERROR_ACCESS_DENIED;
  }
#endif
  Handle xray(OpenBinary(core + L"\\xray.exe"));
  if (!xray.valid()) return GetLastError();
  Handle wintun(OpenBinary(core + L"\\wintun.dll"));
  if (!wintun.valid()) return GetLastError();
  if (!SafeObject(xray.get(), false, true) || !SafeObject(wintun.get(), false, true))
    return ERROR_ACCESS_DENIED;
  DWORD error = VerifyHash(xray.get(), kXraySha256);
  if (error) return error;
  error = VerifyHash(wintun.get(), kWintunSha256);
  if (error) return error;
#ifdef MOONROAD_LIVE_SMOKE
  struct Secret {
    std::string text;
    ~Secret() { if (!text.empty()) SecureZeroMemory(text.data(), text.size()); }
  } config;
  // PROFILE is accepted only after pipe SID, interactive identity and reservation checks.
  // Build exclusively from typed fields; never accept arbitrary Xray JSON or paths.
  if (!requested.empty()) {
    ConnectionParameters parameters;
    if (!DecodeProfile(requested, parameters) ||
        BuildConnectionConfig(parameters, config.text, &plan) || config.text.empty())
      return ERROR_INVALID_DATA;
    if (WaitForSingleObject(stop, 0) != WAIT_TIMEOUT) return ERROR_OPERATION_ABORTED;
    return job.Start(ProcessMode::XrayLiveProfile, config.text, stop);
  }
  // Legacy console smoke only: optional administrator-provisioned profile.
  Handle profile(OpenBinary(root + L"\\profile.bin"));
  if (!profile.valid() || !SafeObject(profile.get(), false, true)) return ERROR_ACCESS_DENIED;
  LARGE_INTEGER length{};
  if (!GetFileSizeEx(profile.get(), &length) || length.QuadPart <= 0 || length.QuadPart > 16384)
    return ERROR_INVALID_DATA;
  Secret raw;
  raw.text.resize(static_cast<size_t>(length.QuadPart));
  DWORD read = 0;
  if (!ReadFile(profile.get(), raw.text.data(), static_cast<DWORD>(raw.text.size()), &read, nullptr) || read != raw.text.size())
    return ERROR_READ_FAULT;
  // DPAPI LocalMachine envelope. The ACL remains the primary access boundary;
  // other machine accounts must not be able to read the protected file.
  DATA_BLOB encrypted{static_cast<DWORD>(raw.text.size()), reinterpret_cast<BYTE*>(raw.text.data())};
  DATA_BLOB clear{};
  if (!CryptUnprotectData(&encrypted, nullptr, nullptr, nullptr, nullptr,
      CRYPTPROTECT_UI_FORBIDDEN, &clear)) return GetLastError();
  struct ClearBlob {
    DATA_BLOB& blob;
    ~ClearBlob() { if (blob.pbData) { SecureZeroMemory(blob.pbData, blob.cbData); LocalFree(blob.pbData); } }
  } guard{clear};
  if (!clear.pbData || !clear.cbData || clear.cbData > 8192) return ERROR_INVALID_DATA;
  ConnectionParameters parameters;
  if (!DecodeProfile(std::string_view(reinterpret_cast<const char*>(clear.pbData), clear.cbData), parameters) || parameters.split_mode != "full" ||
      BuildConnectionConfig(parameters, config.text, &plan) || config.text.empty()) return ERROR_INVALID_DATA;
  // Legacy console smoke only.
  // Never pass the profile on the command line, return it, or log it.
  if (WaitForSingleObject(stop, 0) != WAIT_TIMEOUT) return ERROR_OPERATION_ABORTED;
  return job.Start(ProcessMode::XrayLiveProfile, config.text, stop);
#elif defined(MOONROAD_CORE_SMOKE)
  if (WaitForSingleObject(stop, 0) != WAIT_TIMEOUT) return ERROR_OPERATION_ABORTED;
  ProcessJob job;
  error = job.Start(ProcessMode::XrayProfileTest, config, stop);
  if (error) return error;
  DWORD exit_code = 0;
  const ULONGLONG deadline = GetTickCount64() + 12000;
  do {
    if (WaitForSingleObject(stop, 0) != WAIT_TIMEOUT) { error = ERROR_OPERATION_ABORTED; break; }
    error = job.Wait(100, exit_code);
  } while (error == ERROR_TIMEOUT && GetTickCount64() < deadline);
  const DWORD cleanup = job.Stop(3000);
  if (cleanup) return cleanup;
  if (error) return error;
  return exit_code == 0 ? ERROR_SUCCESS : ERROR_INVALID_DATA;
#else
  // Keep the verified file and directory handles alive across both fixed
  // probes. No caller-supplied configuration is accepted.
  ProcessJob job;
  error = job.Start(ProcessMode::XrayConfigTest);
  if (error) return error;
  DWORD exit_code = 0;
  error = job.Wait(15000, exit_code);
  if (error) return error;  // destructor closes Job and kills child on timeout
  if (exit_code != 0) return ERROR_INVALID_DATA;
  return ProbeTunAdapter();
#endif
}
}  // namespace moonroad
