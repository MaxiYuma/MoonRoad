// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
// WS-05a: fixed Xray startup self-test and test ownership only. No VPN operations.
#include <windows.h>
#include "pipe_server.h"
#include "pipe_io.h"
#include "xray_controller.h"

namespace {
wchar_t kServiceName[] = L"NovaLink.WS05a";

struct ServiceContext {
  SRWLOCK lock = SRWLOCK_INIT;
  SERVICE_STATUS_HANDLE status_handle = nullptr;
  HANDLE stop_event = nullptr;
  DWORD state = SERVICE_START_PENDING;
};

// Call only while holding the context lock. STOPPED is reported exactly once.
BOOL ReportStatus(ServiceContext& context, DWORD state, DWORD error = NO_ERROR) {
  SERVICE_STATUS status{};
  status.dwServiceType = SERVICE_WIN32_OWN_PROCESS;
  status.dwCurrentState = state;
  status.dwControlsAccepted = state == SERVICE_RUNNING
                                  ? SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN
                                  : 0;
  status.dwWin32ExitCode = error;
  if (state == SERVICE_START_PENDING || state == SERVICE_STOP_PENDING) {
    status.dwCheckPoint = 1;
    status.dwWaitHint = state == SERVICE_START_PENDING ? 30000 : 5000;
  }
  context.state = state;
  return SetServiceStatus(context.status_handle, &status);
}

DWORD WINAPI ControlHandler(DWORD control, DWORD, LPVOID, LPVOID raw_context) {
  auto& context = *static_cast<ServiceContext*>(raw_context);
  if (control == SERVICE_CONTROL_INTERROGATE) {
    return NO_ERROR;
  }
  if (control != SERVICE_CONTROL_STOP && control != SERVICE_CONTROL_SHUTDOWN) {
    return ERROR_CALL_NOT_IMPLEMENTED;
  }
  AcquireSRWLockExclusive(&context.lock);
  DWORD result = NO_ERROR;
  if (context.state == SERVICE_RUNNING && context.stop_event != nullptr) {
    if (SetEvent(context.stop_event)) {
      ReportStatus(context, SERVICE_STOP_PENDING);
    } else {
      result = GetLastError();
    }
  }
  ReleaseSRWLockExclusive(&context.lock);
  return result;
}

// Static lifetime keeps the context valid until the dispatcher returns.
ServiceContext g_context;

void WINAPI ServiceMain(DWORD, LPWSTR*) {
  auto& context = g_context;
  context.status_handle = RegisterServiceCtrlHandlerExW(
      kServiceName, ControlHandler, &context);
  if (context.status_handle == nullptr) {
    return;
  }
  AcquireSRWLockExclusive(&context.lock);
  if (!ReportStatus(context, SERVICE_START_PENDING)) {
    const DWORD error = GetLastError();
    ReportStatus(context, SERVICE_STOPPED, error);
    ReleaseSRWLockExclusive(&context.lock);
    return;
  }
  context.stop_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (context.stop_event == nullptr) {
    const DWORD error = GetLastError();
    ReportStatus(context, SERVICE_STOPPED, error);
    ReleaseSRWLockExclusive(&context.lock);
    return;
  }
  // No IPC is available until integrity checks and fixed Xray self-test pass.
  const DWORD self_test = novalink::VerifyAndTestXray();
  if (self_test != ERROR_SUCCESS) {
    CloseHandle(context.stop_event);
    context.stop_event = nullptr;
    ReportStatus(context, SERVICE_STOPPED, self_test);
    ReleaseSRWLockExclusive(&context.lock);
    return;
  }
  // Reserve the endpoint before reporting RUNNING. Fail closed on name collision.
  HANDLE pipe = novalink::CreateEndpoint();
  if (pipe == INVALID_HANDLE_VALUE) {
    const DWORD error = GetLastError();
    CloseHandle(context.stop_event);
    context.stop_event = nullptr;
    ReportStatus(context, SERVICE_STOPPED, error);
    ReleaseSRWLockExclusive(&context.lock);
    return;
  }
  if (!ReportStatus(context, SERVICE_RUNNING)) {
    CloseHandle(pipe);
    const DWORD error = GetLastError();
    CloseHandle(context.stop_event);
    context.stop_event = nullptr;
    ReportStatus(context, SERVICE_STOPPED, error);
    ReleaseSRWLockExclusive(&context.lock);
    return;
  }
  const HANDLE event = context.stop_event;
  ReleaseSRWLockExclusive(&context.lock);

  const DWORD error = novalink::Serve(pipe, event);
  CloseHandle(pipe);
  AcquireSRWLockExclusive(&context.lock);
  if (context.state == SERVICE_RUNNING) {
    ReportStatus(context, SERVICE_STOP_PENDING);
  }
  CloseHandle(event);
  context.stop_event = nullptr;
  ReportStatus(context, SERVICE_STOPPED, error);
  ReleaseSRWLockExclusive(&context.lock);
}
}  // namespace

int main() {
  SERVICE_TABLE_ENTRYW table[] = {{kServiceName, ServiceMain}, {nullptr, nullptr}};
  if (!StartServiceCtrlDispatcherW(table)) {
    return static_cast<int>(GetLastError());
  }
  return 0;
}
