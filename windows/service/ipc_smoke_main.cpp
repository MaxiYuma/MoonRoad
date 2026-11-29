// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
// Manual, network-inert test service. No Xray child, WFP or profile input.
#include <windows.h>
#include <sddl.h>
#include "pipe_io.h"
#include "pipe_server.h"

namespace {
#ifdef NOVALINK_SERVICE_CANDIDATE
wchar_t service_name[] = L"NovaLink.Service";
#elif defined(NOVALINK_LIVE_SMOKE)
wchar_t service_name[] = L"NovaLink.WS05c3c2";
#elif defined(NOVALINK_CORE_SMOKE)
wchar_t service_name[] = L"NovaLink.WS05c3c1";
#elif defined(NOVALINK_PROFILE_SMOKE)
wchar_t service_name[] = L"NovaLink.WS05c3b";
#else
wchar_t service_name[] = L"NovaLink.WS05c3a";
#endif
PSID allowed_sid = nullptr; // immutable until SCM dispatcher exits
SRWLOCK lock = SRWLOCK_INIT;
SERVICE_STATUS_HANDLE status_handle = nullptr;
HANDLE stop_event = nullptr;
DWORD state = SERVICE_START_PENDING;

BOOL Report(DWORD next, DWORD error = ERROR_SUCCESS) {
  SERVICE_STATUS status{};
  status.dwServiceType = SERVICE_WIN32_OWN_PROCESS;
  status.dwCurrentState = next;
  status.dwWin32ExitCode = error;
  status.dwControlsAccepted = next == SERVICE_RUNNING ? SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN : 0;
  if (next == SERVICE_START_PENDING || next == SERVICE_STOP_PENDING) {
    status.dwCheckPoint = 1;
#ifdef NOVALINK_CORE_SMOKE
    status.dwWaitHint = 25000;
#ifdef NOVALINK_LIVE_SMOKE
    status.dwWaitHint = 45000;
#endif
#else
    status.dwWaitHint = 5000;
#endif
  }
  state = next;
  return SetServiceStatus(status_handle, &status);
}
DWORD WINAPI Control(DWORD control, DWORD, LPVOID, LPVOID) {
  if (control == SERVICE_CONTROL_INTERROGATE) return ERROR_SUCCESS;
  if (control != SERVICE_CONTROL_STOP && control != SERVICE_CONTROL_SHUTDOWN) return ERROR_CALL_NOT_IMPLEMENTED;
  AcquireSRWLockExclusive(&lock);
  DWORD error = ERROR_SUCCESS;
  if (state == SERVICE_RUNNING && stop_event) {
    if (SetEvent(stop_event)) Report(SERVICE_STOP_PENDING);
    else error = GetLastError();
  }
  ReleaseSRWLockExclusive(&lock);
  return error;
}
bool IsSystem() {
  HANDLE raw = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &raw)) return false;
  novalink::Handle token(raw);
  alignas(TOKEN_USER) BYTE data[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE]{};
  DWORD used = 0;
  DWORD session = 1;
  return GetTokenInformation(token.get(), TokenUser, data, static_cast<DWORD>(sizeof(data)), &used) &&
      IsWellKnownSid(reinterpret_cast<TOKEN_USER*>(data)->User.Sid, WinLocalSystemSid) &&
      GetTokenInformation(token.get(), TokenSessionId, &session, sizeof(session), &used) && session == 0;
}
void WINAPI Main(DWORD, LPWSTR*) {
  status_handle = RegisterServiceCtrlHandlerExW(service_name, Control, nullptr);
  if (!status_handle) return;
  AcquireSRWLockExclusive(&lock);
  if (!Report(SERVICE_START_PENDING)) {
    const DWORD error = GetLastError(); Report(SERVICE_STOPPED, error);
    ReleaseSRWLockExclusive(&lock); return;
  }
  if (!IsSystem()) { Report(SERVICE_STOPPED, ERROR_ACCESS_DENIED); ReleaseSRWLockExclusive(&lock); return; }
  novalink::Handle stop(CreateEventW(nullptr, TRUE, FALSE, nullptr));
  if (!stop.valid()) { const DWORD error = GetLastError(); Report(SERVICE_STOPPED, error); ReleaseSRWLockExclusive(&lock); return; }
  DWORD final_error = ERROR_SUCCESS;
  {
    novalink::Handle pipe(novalink::CreateEndpoint(allowed_sid));
    if (!pipe.valid()) { const DWORD error = GetLastError(); Report(SERVICE_STOPPED, error); ReleaseSRWLockExclusive(&lock); return; }
    stop_event = stop.get();
    if (!Report(SERVICE_RUNNING)) {
      const DWORD error = GetLastError(); stop_event = nullptr; Report(SERVICE_STOPPED, error);
      ReleaseSRWLockExclusive(&lock); return;
    }
    ReleaseSRWLockExclusive(&lock);
    const DWORD error = novalink::Serve(pipe.get(), stop.get(), allowed_sid);
    AcquireSRWLockExclusive(&lock);
    if (state == SERVICE_RUNNING) Report(SERVICE_STOP_PENDING);
    stop_event = nullptr;
    // Close pipe before reporting STOPPED, while the lock remains held.
    final_error = error;
  }
  Report(SERVICE_STOPPED, final_error);
  ReleaseSRWLockExclusive(&lock);
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (!SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32)) return static_cast<int>(GetLastError());
  // Only a SID provisioned in the administrator-controlled SCM ImagePath.
  if (argc != 2 || !ConvertStringSidToSidW(argv[1], &allowed_sid)) return ERROR_INVALID_PARAMETER;
  if (!IsValidSid(allowed_sid) || IsWellKnownSid(allowed_sid, WinLocalSystemSid) ||
      IsWellKnownSid(allowed_sid, WinBuiltinAdministratorsSid) || IsWellKnownSid(allowed_sid, WinWorldSid)) {
    LocalFree(allowed_sid); return ERROR_INVALID_SID;
  }
  SERVICE_TABLE_ENTRYW table[] = {{service_name, Main}, {nullptr, nullptr}};
  const BOOL ok = StartServiceCtrlDispatcherW(table);
  const DWORD error = ok ? ERROR_SUCCESS : GetLastError();
  LocalFree(allowed_sid);
  return static_cast<int>(error);
}
