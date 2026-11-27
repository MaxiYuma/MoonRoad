// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "process_job.h"
#include "pipe_io.h"
#include <string>
#include <string_view>
#include <vector>

namespace novalink {
namespace {
class Attributes final {
 public:
  ~Attributes() { if (list_) DeleteProcThreadAttributeList(list_); }
  DWORD Initialize() {
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 2, 0, &size);
    if (!size) return ERROR_INVALID_DATA;
    buffer_.resize(size);
    auto candidate = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(buffer_.data());
    if (!InitializeProcThreadAttributeList(candidate, 2, 0, &size)) return GetLastError();
    list_ = candidate;
    return ERROR_SUCCESS;
  }
  LPPROC_THREAD_ATTRIBUTE_LIST get() const { return list_; }
 private:
  std::vector<unsigned char> buffer_;
  LPPROC_THREAD_ATTRIBUTE_LIST list_ = nullptr;
};

DWORD ModulePath(std::wstring& result) {
  wchar_t path[32768]{};
  const DWORD count = GetModuleFileNameW(nullptr, path, static_cast<DWORD>(sizeof(path) / sizeof(path[0])));
  if (!count) return GetLastError();
  if (count >= sizeof(path) / sizeof(path[0])) return ERROR_INSUFFICIENT_BUFFER;
  result.assign(path, count);
  return ERROR_SUCCESS;
}
}  // namespace

ProcessJob::~ProcessJob() {
  // The job is non-inheritable. Closing its last handle kills its entire tree.
  if (job_) CloseHandle(job_);
  if (process_) CloseHandle(process_);
}

DWORD ProcessJob::Start(ProcessMode mode) {
  if (job_ || process_) return ERROR_ALREADY_EXISTS;
  std::wstring executable;
  DWORD error = ModulePath(executable);
  if (error != ERROR_SUCCESS) return error;
  const auto separator = executable.find_last_of(L"\\/");
  if (separator == std::wstring::npos) return ERROR_INVALID_NAME;
  std::wstring directory = executable.substr(0, separator);
  std::wstring args;
  std::string_view input = kFixtureInput;
  switch (mode) {
#ifdef NOVALINK_PROCESS_FIXTURES
    case ProcessMode::FixtureExit: args = L" --fixture-exit"; break;
    case ProcessMode::FixtureWait: args = L" --fixture-wait"; break;
#endif
    case ProcessMode::XrayConfigTest:
      directory += L"\\core";
      executable = directory + L"\\xray.exe";
      args = L" run -test -config stdin:";
      // No listeners, routes, real profiles, secrets or log files.
      input = R"({"log":{"loglevel":"none"},"inbounds":[],"outbounds":[{"protocol":"freedom","tag":"direct"}]})";
      break;
    default: return ERROR_INVALID_PARAMETER;
  }
  // WS-04a only sends tiny constant payloads before process creation. Larger
  // production configs require a cancellable writer, not this test mechanism.
  if (input.empty() || input.size() > 512) return ERROR_INVALID_DATA;
  SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  HANDLE read_raw = nullptr, write_raw = nullptr;
  if (!CreatePipe(&read_raw, &write_raw, &security, 4096)) return GetLastError();
  Handle reader(read_raw);
  {
    Handle writer(write_raw);
    if (!SetHandleInformation(writer.get(), HANDLE_FLAG_INHERIT, 0)) return GetLastError();
    DWORD written = 0;
    if (!WriteFile(writer.get(), input.data(), static_cast<DWORD>(input.size()), &written, nullptr)) return GetLastError();
    if (written != input.size()) return ERROR_WRITE_FAULT;
  }  // EOF is ready before the child starts.
  Handle output(CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           &security, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
  if (!output.valid()) return GetLastError();

  // Use an unnamed non-inheritable job and assign at creation time (Windows 10+).
  HANDLE job = CreateJobObjectW(nullptr, nullptr);
  if (!job) return GetLastError();
  job_ = job;  // destructor covers all following failure paths
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if (!SetInformationJobObject(job_, JobObjectExtendedLimitInformation, &limits,
                               static_cast<DWORD>(sizeof(limits)))) return GetLastError();
  Attributes attributes;
  error = attributes.Initialize();
  if (error != ERROR_SUCCESS) return error;
  HANDLE inherited[] = {reader.get(), output.get()};
  HANDLE jobs[] = {job_};
  if (!UpdateProcThreadAttribute(attributes.get(), 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                 inherited, sizeof(inherited), nullptr, nullptr)) return GetLastError();
  if (!UpdateProcThreadAttribute(attributes.get(), 0, PROC_THREAD_ATTRIBUTE_JOB_LIST,
                                 jobs, sizeof(jobs), nullptr, nullptr)) return GetLastError();
  STARTUPINFOEXW startup{};
  startup.StartupInfo.cb = static_cast<DWORD>(sizeof(startup));
  startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  startup.StartupInfo.hStdInput = reader.get();
  startup.StartupInfo.hStdOutput = output.get();
  startup.StartupInfo.hStdError = output.get();
  startup.lpAttributeList = attributes.get();
  PROCESS_INFORMATION info{};
  std::wstring command = L"\"" + executable + L"\"" + args;
  if (!CreateProcessW(executable.c_str(), command.data(), nullptr, nullptr, TRUE,
                      CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT,
                      nullptr, directory.c_str(), &startup.StartupInfo, &info)) return GetLastError();
  process_ = info.hProcess;
  CloseHandle(info.hThread);
  return ERROR_SUCCESS;
}

DWORD ProcessJob::Wait(DWORD timeout_ms, DWORD& exit_code) const {
  if (!process_) return ERROR_INVALID_HANDLE;
  const DWORD result = WaitForSingleObject(process_, timeout_ms);
  if (result == WAIT_TIMEOUT) return ERROR_TIMEOUT;
  if (result != WAIT_OBJECT_0) return GetLastError();
  return GetExitCodeProcess(process_, &exit_code) ? ERROR_SUCCESS : GetLastError();
}

DWORD ProcessJob::Stop(DWORD timeout_ms) {
  if (!process_ || !job_) return ERROR_INVALID_HANDLE;
  if (!CloseHandle(job_)) return GetLastError();
  job_ = nullptr;
  DWORD exit_code = 0;
  const DWORD error = Wait(timeout_ms, exit_code);
  if (error != ERROR_SUCCESS) return error;
  CloseHandle(process_);
  process_ = nullptr;
  return ERROR_SUCCESS;
}
}  // namespace novalink
