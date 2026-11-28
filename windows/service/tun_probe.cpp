// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include "tun_probe.h"
#include "process_job.h"
#include "pipe_io.h"
#include <string>

namespace novalink {
namespace {
constexpr wchar_t kTestAlias[] = L"NovaLink-WS05c11-TUN";
constexpr wchar_t kOldAlias[] = L"NovaLink-WS05c-TUN";
constexpr wchar_t kAppAlias[] = L"NovaLink-TUN";
constexpr ULONGLONG kCleanupTimeoutMs = 20000;
constexpr ULONGLONG kStableAbsentMs = 1000;

struct Snapshot {
  bool present = false;
  bool up = false;
  bool default_route = false;
  bool app_present = false;
  NET_LUID luid{};
  bool tracked_route = false;
  ULONG tracked_route_count = 0;
  ULONG oper_status = 0;
  ULONG interface_index = 0;
};

// Read-only IP Helper calls: do not create/delete routes or alter adapters.
DWORD ReadSnapshot(Snapshot& state, NET_LUID tracked = {}) {
  state = {};
  PMIB_IF_TABLE2 interfaces = nullptr;
  DWORD error = GetIfTable2(&interfaces);
  if (error != NO_ERROR) return error;
  for (ULONG i = 0; i < interfaces->NumEntries; ++i) {
    const auto& row = interfaces->Table[i];
    if (CompareStringOrdinal(row.Alias, -1, kAppAlias, -1, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(row.Alias, -1, kOldAlias, -1, TRUE) == CSTR_EQUAL)
      state.app_present = true;
    const bool alias_matches =
        CompareStringOrdinal(row.Alias, -1, kTestAlias, -1, TRUE) == CSTR_EQUAL;
    const bool luid_matches = tracked.Value != 0 && row.InterfaceLuid.Value == tracked.Value;
    if (!alias_matches && !luid_matches) continue;
    if (state.present) {
      FreeMibTable(interfaces);
      return ERROR_DUP_NAME;
    }
    state.present = true;
    state.up = row.OperStatus == IfOperStatusUp;
    state.oper_status = static_cast<ULONG>(row.OperStatus);
    state.interface_index = row.InterfaceIndex;
    state.luid = row.InterfaceLuid;
  }
  FreeMibTable(interfaces);
  if (!state.present && tracked.Value == 0) return ERROR_SUCCESS;
  PMIB_IPFORWARD_TABLE2 routes = nullptr;
  error = GetIpForwardTable2(AF_UNSPEC, &routes);
  if (error != NO_ERROR) return error;
  for (ULONG i = 0; i < routes->NumEntries; ++i) {
    const auto& row = routes->Table[i];
    // No default or split-default route is acceptable on the probe adapter.
    // Treat any /1 conservatively as forbidden, regardless of prefix.
    if (tracked.Value != 0 && row.InterfaceLuid.Value == tracked.Value) {
      state.tracked_route = true;
      ++state.tracked_route_count;
    }
    if (state.present && row.InterfaceLuid.Value == state.luid.Value &&
        row.DestinationPrefix.PrefixLength <= 1)
      state.default_route = true;
  }
  FreeMibTable(routes);
  return ERROR_SUCCESS;
}
// Append bounded, fixed diagnostic fields only after the child has exited.
// The controller has already validated the protected parent and log ACLs.
DWORD AppendDiagnostic(const std::string& text) {
  wchar_t module[32768]{};
  const DWORD count = GetModuleFileNameW(nullptr, module, 32768);
  if (!count || count >= 32768) return ERROR_INVALID_DATA;
  std::wstring path(module, count);
  const auto slash = path.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return ERROR_INVALID_NAME;
  path.resize(slash);
  path += L"\\tun-probe.log";
  Handle log(CreateFileW(path.c_str(), FILE_APPEND_DATA | FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
  if (!log.valid()) return GetLastError();
  BY_HANDLE_FILE_INFORMATION info{};
  if (GetFileType(log.get()) != FILE_TYPE_DISK ||
      !GetFileInformationByHandle(log.get(), &info) || info.nNumberOfLinks != 1 ||
      (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)))
    return ERROR_ACCESS_DENIED;
  DWORD written = 0;
  if (!WriteFile(log.get(), text.data(), static_cast<DWORD>(text.size()), &written, nullptr))
    return GetLastError();
  return written == text.size() ? ERROR_SUCCESS : ERROR_WRITE_FAULT;
}

std::string SnapshotLine(const Snapshot& state, ULONGLONG elapsed) {
  return "NovaLink cleanup: ms=" + std::to_string(elapsed) +
      " present=" + std::to_string(state.present) +
      " oper=" + std::to_string(state.oper_status) +
      " index=" + std::to_string(state.interface_index) +
      " luid=" + std::to_string(state.luid.Value) +
      " tracked_routes=" + std::to_string(state.tracked_route_count) + "\r\n";
}
}  // namespace

DWORD ProbeTunAdapter() {
  Snapshot state{};
  DWORD error = ReadSnapshot(state);
  if (error != ERROR_SUCCESS) return error;
  // Never reuse an existing adapter or interfere with the regular client.
  if (state.present || state.app_present) return ERROR_ALREADY_EXISTS;
  DWORD result = ERROR_TIMEOUT;
  NET_LUID observed{};
  DWORD graceful = ERROR_NOT_READY, graceful_exit = STILL_ACTIVE, stopped = ERROR_NOT_READY;
  {
    ProcessJob job;
    error = job.Start(ProcessMode::XrayTunProbe);
    if (error != ERROR_SUCCESS) return error;
    const ULONGLONG deadline = GetTickCount64() + 8000;
    while (GetTickCount64() < deadline) {
      DWORD exit_code = 0;
      error = job.Wait(0, exit_code);
      if (error != ERROR_TIMEOUT) {
        result = error == ERROR_SUCCESS ? ERROR_PROCESS_ABORTED : error;
        break;
      }
      error = ReadSnapshot(state);
      if (error != ERROR_SUCCESS) { result = error; break; }
      if (state.present) {
        if (observed.Value != 0 && observed.Value != state.luid.Value) {
          result = ERROR_INVALID_DATA;
          break;
        }
        observed = state.luid;
      }
      if (state.default_route || state.app_present) {
        result = ERROR_INVALID_DATA;
        break;
      }
      if (state.present && state.up) {
        // Ensure the child has not exited immediately after adapter creation.
        error = job.Wait(300, exit_code);
        if (error != ERROR_TIMEOUT) {
          result = error == ERROR_SUCCESS ? ERROR_PROCESS_ABORTED : error;
          break;
        }
        error = ReadSnapshot(state);
        result = error != ERROR_SUCCESS ? error :
            (state.present && state.up && state.luid.Value == observed.Value &&
             !state.default_route && !state.app_present
                 ? ERROR_SUCCESS : ERROR_INVALID_DATA);
        break;
      }
      Sleep(100);
    }
    // Only signal the isolated child after it has been proven ready.
    // The Job remains armed as a fallback in all failure paths.
    if (result == ERROR_SUCCESS) {
      graceful = job.RequestGracefulStop(5000, graceful_exit);
      if (graceful != ERROR_SUCCESS) result = graceful;
      else if (graceful_exit != 0) result = ERROR_PROCESS_ABORTED;
    }
    // Close only our Job, even after a normal exit. Never touch other Xray.
    stopped = job.Stop(3000);
    if (stopped != ERROR_SUCCESS && result == ERROR_SUCCESS) result = stopped;
  } // Destructor closes remaining handles and the private console.
  const std::string summary = "\r\nNovaLink shutdown: graceful_status=" + std::to_string(graceful) +
      " child_exit=" + std::to_string(graceful_exit) +
      " job_stop=" + std::to_string(stopped) +
      " result=" + std::to_string(result) +
      " observed_luid=" + std::to_string(observed.Value) + "\r\n";
  error = AppendDiagnostic(summary);
  if (error != ERROR_SUCCESS) return error;
  // Windows may retain the interface briefly after abrupt Job termination.
  // Do not delete interfaces or routes. Require stable absence of the alias,
  // observed LUID, and all routes associated with that LUID.
  const ULONGLONG cleanup_start = GetTickCount64();
  const ULONGLONG cleanup_deadline = cleanup_start + kCleanupTimeoutMs;
  ULONGLONG next_log = 0;
  ULONGLONG absent_since = 0;
  do {
    error = ReadSnapshot(state, observed);
    if (error != ERROR_SUCCESS) return error;
    const ULONGLONG elapsed = GetTickCount64() - cleanup_start;
    if (elapsed >= next_log) {
      error = AppendDiagnostic(SnapshotLine(state, elapsed));
      if (error != ERROR_SUCCESS) return error;
      next_log = elapsed + 1000;
    }
    if (state.present && observed.Value == 0) {
      observed = state.luid;
    }
    if (state.present || state.tracked_route) {
      absent_since = 0;
      if (state.present && observed.Value != state.luid.Value)
        return ERROR_INVALID_DATA;
    } else {
      const ULONGLONG now = GetTickCount64();
      if (absent_since == 0) absent_since = now;
      if (now - absent_since >= kStableAbsentMs) {
        error = AppendDiagnostic("NovaLink cleanup: stable absence; result=" + std::to_string(result) + "\r\n");
        return error == ERROR_SUCCESS ? result : error;
      }
    }
    Sleep(100);
  } while (GetTickCount64() < cleanup_deadline);
  error = AppendDiagnostic(SnapshotLine(state, GetTickCount64() - cleanup_start) +
      "NovaLink cleanup: timeout\r\n");
  return error == ERROR_SUCCESS ? ERROR_BUSY : error;
}
}  // namespace novalink
