// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
// Development-only desktop bridge. No secrets in arguments or output.
#include "native_connect_guard.h"
#include "async_wire.h"
#include "pipe_io.h"
#include "protocol.h"
#include "profile_wire.h"
#include <iostream>
#include <string>
#include <vector>
#include <cstdio>
#include <fcntl.h>
#include <io.h>
namespace {
bool IsExpectedService(HANDLE pipe) {
  ULONG pid = 0;
  if (!GetNamedPipeServerProcessId(pipe, &pid) || pid == 0) return false;
  SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!scm) return false;
  SC_HANDLE service = OpenServiceW(scm, moonroad::kScmName, SERVICE_QUERY_STATUS);
  SERVICE_STATUS_PROCESS status{};
  DWORD needed = 0;
  const bool ok = service && QueryServiceStatusEx(service, SC_STATUS_PROCESS_INFO,
      reinterpret_cast<LPBYTE>(&status), sizeof(status), &needed) &&
      status.dwCurrentState == SERVICE_RUNNING && status.dwProcessId == pid;
  if (service) CloseServiceHandle(service);
  CloseServiceHandle(scm);
  return ok;
}

int Fail(DWORD error) { std::cerr << "IPC " << error << '\n'; return 1; }
}
int main() {
  using namespace moonroad;
  if (_setmode(_fileno(stdin), _O_BINARY) == -1 ||
      _setmode(_fileno(stdout), _O_BINARY) == -1) return Fail(ERROR_INVALID_HANDLE);
  struct Request {
    std::string data;
    ~Request() { if (!data.empty()) SecureZeroMemory(data.data(), data.size()); }
  } request;
  struct Buffer {
    std::vector<char> bytes = std::vector<char>(kProfileMaxMessage + 1);
    ~Buffer() { SecureZeroMemory(bytes.data(), bytes.size()); }
  } input;
  const size_t length = std::fread(input.bytes.data(), 1, input.bytes.size(), stdin);
  if (std::ferror(stdin) || !length || length > kProfileMaxMessage) return Fail(ERROR_INVALID_DATA);
  request.data.assign(input.bytes.data(), length);
  auto& command = request.data;
  // Fixed local diagnostic, no arguments or privileged IPC. A local clear
  // never authorizes CONNECT; the authenticated service checks again.
  if (command == "GUARD 1\n") {
    std::cout << native_guard::Reply();
    return std::cout ? 0 : 1;
  }
  std::uint64_t result_id=0;
  if (!IsAsyncProfile(command) && !IsAsyncDisconnect(command) && !IsResultRequest(command,result_id) && command != "STATUS 1\n" && command != "OWNER 1\n" && command != "CLAIM 1\n" &&
      command != "RELEASE 1\n" && command != "DISCONNECT 1\n" &&
      command != "READY 1\n" && command != "TRAFFIC 1\n" && command != "RECOVERY 1\n" && command != "TIMING 1\n" && !IsProfileRequest(command)) return Fail(ERROR_INVALID_DATA);
  if (!WaitNamedPipeW(kPipeName, 3000)) return Fail(GetLastError());
  Handle pipe(CreateFileW(kPipeName, FILE_READ_DATA | FILE_WRITE_DATA | FILE_READ_ATTRIBUTES | SYNCHRONIZE,
      0, nullptr, OPEN_EXISTING, FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr));
  if (!pipe.valid()) return Fail(GetLastError());
  if (!IsExpectedService(pipe.get())) return Fail(ERROR_ACCESS_DENIED);
  Handle stop(CreateEventW(nullptr, TRUE, FALSE, nullptr));
  if (!stop.valid()) return Fail(GetLastError());
  DWORD count = 0;
  DWORD error = Transfer(pipe.get(), true, command.data(), static_cast<DWORD>(command.size()), count, stop.get(), 10000);
  if (error || count != command.size()) return Fail(error ? error : ERROR_WRITE_FAULT);
  char output[kMaxMessage]{};
  error = Transfer(pipe.get(), false, output, sizeof(output), count, stop.get(), 75000);
  if (error || !count || output[count-1] != '\n') return Fail(error ? error : ERROR_INVALID_DATA);
  // Fixed service is authenticated above. Client still validates exact replies.
  std::cout.write(output, count);
  return std::cout ? 0 : 1;
}
