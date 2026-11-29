// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
// Test client only: no secrets, no VPN commands, no installation.
#include "pipe_io.h"
#include "protocol.h"
#ifdef NOVALINK_PROFILE_SMOKE
#include "profile_fixtures.h"
#endif
#include <iostream>
#include <string>

namespace {
// Compare the endpoint PID to the registered, running test service.
// This is a test-time sanity check, not a production authentication protocol.
bool IsExpectedService(HANDLE pipe) {
  ULONG pid = 0;
  if (!GetNamedPipeServerProcessId(pipe, &pid) || pid == 0) return false;
  SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!scm) return false;
  SC_HANDLE service = OpenServiceW(scm, novalink::kScmName, SERVICE_QUERY_STATUS);
  SERVICE_STATUS_PROCESS status{};
  DWORD needed = 0;
  const bool ok = service && QueryServiceStatusEx(service, SC_STATUS_PROCESS_INFO,
      reinterpret_cast<LPBYTE>(&status), sizeof(status), &needed) &&
      status.dwCurrentState == SERVICE_RUNNING && status.dwProcessId == pid;
  if (service) CloseServiceHandle(service);
  CloseServiceHandle(scm);
  return ok;
}

int Fail(const char* step, DWORD error) {
  std::cerr << step << ": " << error << '\n';
  return 1;
}
}  // namespace

int main(int argc, char** argv) {
  using namespace novalink;
  const std::string mode = argc == 2 ? argv[1] : "";
  std::string request, expected;
#ifdef NOVALINK_LIVE_SMOKE
  if (mode == "connect") { request = "CONNECT 1\n"; expected = "OK CONNECT 1\n"; }
  else if (mode == "connect-denied") { request = "CONNECT 1\n"; expected = "ERR OWNER\n"; }
  else if (mode == "connect-busy") { request = "CONNECT 1\n"; expected = "ERR BUSY\n"; }
  else if (mode == "release-busy") { request = "RELEASE 1\n"; expected = "ERR BUSY\n"; }
  else if (mode == "disconnect") { request = "DISCONNECT 1\n"; expected = "OK DISCONNECT 1\n"; }
  else if (mode == "disconnect-idle") { request = "DISCONNECT 1\n"; expected = "ERR STATE\n"; }
  else if (mode == "status") { request = "STATUS 1\n"; expected = "OK STATUS 1 DISCONNECTED\n"; }
  else if (mode == "ready") { request = "READY 1\n"; expected = "OK READY 1\n"; }
  else if (mode == "connected") { request = "STATUS 1\n"; expected = "OK STATUS 1 CONNECTED\n"; }
  else if (mode == "error") { request = "STATUS 1\n"; expected = "OK STATUS 1 ERROR\n"; }
  else
#endif
  if (mode == "hello") { request = "HELLO 1\n"; expected = "OK HELLO 1\n"; }
  else if (mode == "status") { request = "STATUS 1\n"; expected = "OK STATUS 1 RUNNING\n"; }
  else if (mode == "owner-free") { request = "OWNER 1\n"; expected = "OK OWNER 1 FREE\n"; }
  else if (mode == "owner-self") { request = "OWNER 1\n"; expected = "OK OWNER 1 SELF\n"; }
  else if (mode == "owner-other") { request = "OWNER 1\n"; expected = "OK OWNER 1 OTHER\n"; }
  else if (mode == "claim") { request = "CLAIM 1\n"; expected = "OK CLAIM 1\n"; }
  else if (mode == "claim-denied") { request = "CLAIM 1\n"; expected = "ERR OWNER\n"; }
  else if (mode == "release") { request = "RELEASE 1\n"; expected = "OK RELEASE 1\n"; }
  else if (mode == "release-denied") { request = "RELEASE 1\n"; expected = "ERR OWNER\n"; }
  else if (mode == "spoof") { request = "CLAIM 1 S-1-5-18\n"; expected = "ERR REQUEST\n"; }
#ifdef NOVALINK_IPC_SMOKE
  else if (mode == "validate") { request = "VALIDATE 1 TLS\n"; expected = "OK VALIDATE 1\n"; }
  else if (mode == "validate-denied") { request = "VALIDATE 1 TLS\n"; expected = "ERR OWNER\n"; }
  else if (mode == "validate-invalid") { request = "VALIDATE 1 BAD\n"; expected = "ERR CONFIG\n"; }
  else if (mode == "validate-extra") { request = "VALIDATE 1 TLS arbitrary\n"; expected = "ERR REQUEST\n"; }
  else if (mode == "write-denied") { }
#endif
#ifdef NOVALINK_PROFILE_SMOKE
  else if (mode == "profile-denied") { request = EncodeProfile(ProfileFixture("tls")); expected = "ERR OWNER\n"; }
  else if (mode == "profile-tls" || mode == "profile-reality" || mode == "profile-raw" ||
           mode == "profile-ws" || mode == "profile-xhttp" || mode == "profile-include" ||
           mode == "profile-exclude" || mode == "profile-domains" || mode == "profile-large"
#ifdef NOVALINK_CORE_SMOKE
           || mode == "profile-huge"
#endif
           ) {
    request = EncodeProfile(ProfileFixture(std::string_view(mode).substr(8)));
#ifdef NOVALINK_CORE_SMOKE
    expected = "OK CORETEST 1\n";
#else
    expected = "OK PROFILE 1\n";
#endif
#ifdef NOVALINK_CORE_SMOKE
  } else if (mode == "profile-unapproved") {
    auto p = ProfileFixture("tls"); p.address = "example.org";
    request = EncodeProfile(p); expected = "ERR FIXTURE\n";
#endif
  } else if (mode == "profile-invalid") {
    auto p = ProfileFixture("tls"); p.port = 0; request = EncodeProfile(p); expected = "ERR CONFIG\n";
  } else if (mode == "profile-truncated" || mode == "profile-extra" || mode == "profile-bad-length") {
    request = EncodeProfile(ProfileFixture("tls"));
    if (mode == "profile-truncated") request.pop_back();
    else if (mode == "profile-extra") request += 'x';
    else request.replace(kProfileMagic.size() + 4, 4, 4, static_cast<char>(0xff));
    expected = "ERR FORMAT\n";
  } else if (mode == "profile-oversize") {
    request = EncodeProfile(ProfileFixture("tls")); request.resize(kProfileMaxMessage + 1, 'x');
  }
#endif
  else if (mode == "disconnect") { request = "DISCONNECT 1\n"; expected = "ERR REQUEST\n"; }
  else if (mode == "invalid") { request = "CONNECT 1\n"; expected = "ERR REQUEST\n"; }
  else if (mode == "version") { request = "HELLO 999\n"; expected = "ERR REQUEST\n"; }
  else if (mode == "malformed") { request = "HELLO\n"; expected = "ERR FORMAT\n"; }
  else if (mode == "oversize") { request.assign(256, 'X'); }
  else if (mode != "idle") {
    std::cerr << "Usage: NovaLink.Service.Probe hello|status|invalid|version|malformed|oversize|idle|owner-free|owner-self|owner-other|claim|claim-denied|release|release-denied|spoof|disconnect\n";
    return 2;
  }
#ifdef NOVALINK_PROFILE_SMOKE
  if (mode.compare(0, 8, "profile-") == 0 && request.empty()) return Fail("Fixture encoding", ERROR_INVALID_DATA);
#endif
  if (!WaitNamedPipeW(kPipeName, 3000)) return Fail("WaitNamedPipe", GetLastError());
#ifdef NOVALINK_IPC_SMOKE
  if (mode == "write-denied") {
    Handle broad(CreateFileW(kPipeName, GENERIC_WRITE, 0, nullptr, OPEN_EXISTING,
        SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr));
    const DWORD error = broad.valid() ? ERROR_SUCCESS : GetLastError();
    if (error != ERROR_ACCESS_DENIED) return Fail("Broad access was not denied", error);
    std::cout << "PASS broad pipe access denied\n";
    return 0;
  }
#endif
  Handle pipe(CreateFileW(kPipeName, FILE_READ_DATA | FILE_WRITE_DATA |
      FILE_READ_ATTRIBUTES | SYNCHRONIZE, 0, nullptr, OPEN_EXISTING,
      FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr));
  if (!pipe.valid()) return Fail("CreateFile", GetLastError());
  if (!IsExpectedService(pipe.get())) return Fail("Unexpected service endpoint", ERROR_ACCESS_DENIED);
  Handle stop(CreateEventW(nullptr, TRUE, FALSE, nullptr));
  if (!stop.valid()) return Fail("CreateEvent", GetLastError());
  DWORD count = 0;
  if (mode != "idle") {
    const DWORD error = Transfer(pipe.get(), true, request.data(),
        static_cast<DWORD>(request.size()), count, stop.get());
    if (error != ERROR_SUCCESS || count != request.size()) {
#ifdef NOVALINK_PROFILE_SMOKE
      if (mode == "profile-oversize" && (error == ERROR_BROKEN_PIPE || error == ERROR_NO_DATA ||
          error == ERROR_PIPE_NOT_CONNECTED)) {
        std::cout << "PASS disconnected: " << mode << '\n'; return 0;
      }
#endif
      return Fail("Write", error);
    }
  }
  char buffer[kMaxMessage]{};
  std::string reply;
#ifdef NOVALINK_LIVE_SMOKE
  const ULONGLONG deadline = GetTickCount64() + 75000;
#elif defined(NOVALINK_CORE_SMOKE)
  const ULONGLONG deadline = GetTickCount64() + 30000;
#else
  const ULONGLONG deadline = GetTickCount64() + 6000;
#endif
  while (reply.size() < kMaxMessage) {
    const ULONGLONG now = GetTickCount64();
    if (now >= deadline) return Fail("Read deadline", ERROR_TIMEOUT);
    const DWORD error = Transfer(pipe.get(), false, buffer,
        static_cast<DWORD>(kMaxMessage - reply.size()), count, stop.get(),
        static_cast<DWORD>(deadline - now));
    if (error != ERROR_SUCCESS) {
      if ((mode == "oversize" || mode == "idle"
#ifdef NOVALINK_PROFILE_SMOKE
           || mode == "profile-oversize"
#endif
          ) && reply.empty() &&
          (error == ERROR_BROKEN_PIPE || error == ERROR_NO_DATA ||
           error == ERROR_PIPE_NOT_CONNECTED)) {
        std::cout << "PASS disconnected: " << mode << '\n';
        return 0;
      }
      return Fail("Read", error);
    }
    if (count == 0) return Fail("Empty read", ERROR_INVALID_DATA);
    reply.append(buffer, count);
    if (reply.back() == '\n') break;
  }
#ifdef NOVALINK_LIVE_SMOKE
  if (mode == "ready" && reply == "ERR LIVE 183\n") {
    std::cout << "ERR LIVE 183\n";
    return 183;
  }
#endif
  if (expected.empty() || reply != expected) {
#ifdef NOVALINK_CORE_SMOKE
    if (reply.compare(0, 9, "ERR CORE ") == 0 || reply.compare(0, 9, "ERR LIVE ") == 0) std::cerr << reply;
#ifdef NOVALINK_LIVE_SMOKE
    if (reply.compare(0, 12, "OK STATUS 1 ") == 0) std::cerr << reply;
#endif
#endif
    return Fail("Unexpected reply", ERROR_INVALID_DATA);
  }
  std::cout << "PASS " << reply;
  return 0;
}
