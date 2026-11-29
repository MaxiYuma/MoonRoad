// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>

namespace novalink {
#ifdef NOVALINK_SERVICE_CANDIDATE
inline constexpr wchar_t kPipeName[] = LR"(\\.\pipe\NovaLink.Service.v1)";
inline constexpr wchar_t kScmName[] = L"NovaLink.Service";
#elif defined(NOVALINK_LIVE_SMOKE)
inline constexpr wchar_t kPipeName[] = LR"(\\.\pipe\NovaLink.WS05c3c2.v1)";
inline constexpr wchar_t kScmName[] = L"NovaLink.WS05c3c2";
#elif defined(NOVALINK_CORE_SMOKE)
inline constexpr wchar_t kPipeName[] = LR"(\\.\pipe\NovaLink.WS05c3c1.v1)";
inline constexpr wchar_t kScmName[] = L"NovaLink.WS05c3c1";
#elif defined(NOVALINK_PROFILE_SMOKE)
inline constexpr wchar_t kPipeName[] = LR"(\\.\pipe\NovaLink.WS05c3b.v1)";
inline constexpr wchar_t kScmName[] = L"NovaLink.WS05c3b";
#elif defined(NOVALINK_IPC_SMOKE)
inline constexpr wchar_t kPipeName[] = LR"(\\.\pipe\NovaLink.WS05c3a.v1)";
inline constexpr wchar_t kScmName[] = L"NovaLink.WS05c3a";
#else
inline constexpr wchar_t kPipeName[] = LR"(\\.\pipe\NovaLink.WS05c1.v1)";
inline constexpr wchar_t kScmName[] = L"NovaLink.WS05c1";
#endif
inline constexpr DWORD kIoTimeoutMs = 3000;

class Handle {
 public:
  explicit Handle(HANDLE value = nullptr) : value_(value) {}
  ~Handle() { if (valid()) CloseHandle(value_); }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  HANDLE get() const { return value_; }
  bool valid() const { return value_ != nullptr && value_ != INVALID_HANDLE_VALUE; }
  void reset(HANDLE value = nullptr) { if (valid()) CloseHandle(value_); value_ = value; }
 private:
  HANDLE value_;
};

// An OVERLAPPED and its buffer must remain alive until cancellation completes.
// Wait for completion even if CancelIoEx races with a successful operation.
inline DWORD Complete(HANDLE pipe, OVERLAPPED& ov, BOOL immediate,
                      DWORD immediate_error, DWORD& count, HANDLE stop,
                      DWORD timeout) {
  if (immediate) return ERROR_SUCCESS;
  if (immediate_error != ERROR_IO_PENDING) return immediate_error;
  HANDLE events[] = {stop, ov.hEvent};
  const DWORD wait = WaitForMultipleObjects(2, events, FALSE, timeout);
  if (wait == WAIT_OBJECT_0 + 1) {
    return GetOverlappedResult(pipe, &ov, &count, FALSE)
        ? ERROR_SUCCESS : GetLastError();
  }
  const DWORD error = wait == WAIT_TIMEOUT ? ERROR_TIMEOUT :
      (wait == WAIT_OBJECT_0 ? ERROR_OPERATION_ABORTED : GetLastError());
  CancelIoEx(pipe, &ov);
  GetOverlappedResult(pipe, &ov, &count, TRUE);
  return error;
}

inline DWORD Transfer(HANDLE pipe, bool writing, void* buffer, DWORD size,
                      DWORD& count, HANDLE stop, DWORD timeout = kIoTimeoutMs) {
  count = 0;
  Handle event(CreateEventW(nullptr, TRUE, FALSE, nullptr));
  if (!event.valid()) return GetLastError();
  OVERLAPPED ov{};
  ov.hEvent = event.get();
  const BOOL immediate = writing ? WriteFile(pipe, buffer, size, &count, &ov)
                                 : ReadFile(pipe, buffer, size, &count, &ov);
  const DWORD error = immediate ? ERROR_SUCCESS : GetLastError();
  return Complete(pipe, ov, immediate, error, count, stop, timeout);
}
}  // namespace novalink
