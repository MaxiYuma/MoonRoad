// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "pipe_server.h"
#include "pipe_io.h"
#include "session_owner.h"
#include <sddl.h>
#include <cstdlib>
#include <cstring>
#ifdef MOONROAD_IPC_SMOKE
#include "ipc_smoke_policy.h"
#include <string>
#ifdef MOONROAD_PROFILE_SMOKE
#include "profile_smoke_policy.h"
#ifdef MOONROAD_CORE_SMOKE
#ifdef MOONROAD_LIVE_SMOKE
#include "live_controller.h"
#ifdef MOONROAD_SERVICE_CANDIDATE
#include "async_live_controller.h"
#endif
#else
#include "core_smoke_policy.h"
#include "xray_controller.h"
#endif
#endif
#include <vector>
#endif
#endif

namespace moonroad {
namespace {
#ifdef MOONROAD_LIVE_SMOKE
#ifdef MOONROAD_SERVICE_CANDIDATE
struct AsyncWindowsPlatform {
  using Stop = HANDLE;
  static std::uint64_t Now() { return GetTickCount64(); }
  static void Scrub(char* bytes, size_t count) { SecureZeroMemory(bytes,count); }
};
using PipeLiveController = AsyncLiveController<LiveController,AsyncWindowsPlatform>;
#else
using PipeLiveController = LiveController;
#endif
#endif
bool ReadInteractiveIdentity(HANDLE pipe, SessionIdentity& identity
#ifdef MOONROAD_IPC_SMOKE
    , PSID allowed_sid
#endif
    ) {
  // Identity must be taken from the last message, not a client-supplied PID/SID.
  if (!ImpersonateNamedPipeClient(pipe)) return false;
  HANDLE raw = nullptr;
  bool allowed = false;
  if (OpenThreadToken(GetCurrentThread(), TOKEN_QUERY, TRUE, &raw)) {
    Handle token(raw);
    BYTE sid[SECURITY_MAX_SID_SIZE]{};
    DWORD sid_size = sizeof(sid);
    BOOL member = FALSE;
    DWORD session = 0;
    DWORD returned = 0;
    SECURITY_IMPERSONATION_LEVEL level = SecurityAnonymous;
    DWORD level_size = 0;
    allowed = GetTokenInformation(token.get(), TokenImpersonationLevel,
                  &level, sizeof(level), &level_size) &&
              level >= SecurityIdentification &&
              CreateWellKnownSid(WinInteractiveSid, nullptr, sid, &sid_size) &&
              CheckTokenMembership(token.get(), sid, &member) && member &&
              GetTokenInformation(token.get(), TokenSessionId, &session,
                  sizeof(session), &returned) && session != 0;
    if (allowed) {
      alignas(TOKEN_USER) BYTE user[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE]{};
      TOKEN_STATISTICS stats{};
      allowed = GetTokenInformation(token.get(), TokenUser, user,
                    static_cast<DWORD>(sizeof(user)), &returned) &&
                GetTokenInformation(token.get(), TokenStatistics, &stats,
                    sizeof(stats), &returned);
      if (allowed) {
        const auto* token_user = reinterpret_cast<const TOKEN_USER*>(user);
        const PSID user_sid = token_user->User.Sid;
        if (!IsValidSid(user_sid)
#ifdef MOONROAD_IPC_SMOKE
            || !EqualSid(user_sid, allowed_sid)
#endif
            ) {
          allowed = false;
        } else {
          const DWORD size = GetLengthSid(user_sid);
          if (size > identity.sid.size() || size == 0) {
            allowed = false;
          } else {
            std::memcpy(identity.sid.data(), user_sid, size);
            identity.sid_size = size;
            identity.logon_low = stats.AuthenticationId.LowPart;
            identity.logon_high = stats.AuthenticationId.HighPart;
            identity.session = session;
            allowed = identity.valid();
          }
        }
      }
    }
  }
  // Never continue serving in an impersonated context.
  if (!RevertToSelf()) std::abort();
  return allowed;
}

DWORD Accept(HANDLE pipe, HANDLE stop
#ifdef MOONROAD_LIVE_SMOKE
    , PipeLiveController& live
#endif
    ) {
  Handle event(CreateEventW(nullptr, TRUE, FALSE, nullptr));
  if (!event.valid()) return GetLastError();
  OVERLAPPED ov{};
  ov.hEvent = event.get();
  const BOOL immediate = ConnectNamedPipe(pipe, &ov);
  const DWORD error = immediate ? ERROR_SUCCESS : GetLastError();
  if (error == ERROR_PIPE_CONNECTED) return ERROR_SUCCESS;
  DWORD count = 0;
#ifdef MOONROAD_LIVE_SMOKE
  if (immediate || error != ERROR_IO_PENDING) return error;
  HANDLE events[] = {stop, event.get()};
  for (;;) {
    const DWORD wait = WaitForMultipleObjects(2, events, FALSE, 500);
    if (wait == WAIT_TIMEOUT) { live.Tick(); continue; }
    if (wait == WAIT_OBJECT_0 + 1)
      return GetOverlappedResult(pipe, &ov, &count, FALSE) ? ERROR_SUCCESS : GetLastError();
    const DWORD result = wait == WAIT_OBJECT_0 ? ERROR_OPERATION_ABORTED : GetLastError();
    CancelIoEx(pipe, &ov);
    GetOverlappedResult(pipe, &ov, &count, TRUE);
    return result;
  }
#else
  return Complete(pipe, ov, immediate, error, count, stop, INFINITE);
#endif
}

void Exchange(HANDLE pipe, HANDLE stop,
#ifdef MOONROAD_LIVE_SMOKE
    PipeLiveController& live
#else
    SessionOwner& owner
#endif
#ifdef MOONROAD_IPC_SMOKE
    , PSID allowed_sid
#endif
    ) {
#if defined(MOONROAD_PROFILE_SMOKE)
  // One bounded buffer, even for malformed messages. Scrub raw bytes on all exits.
  struct RequestBuffer {
    std::vector<char> bytes = std::vector<char>(kProfileMaxMessage);
    ~RequestBuffer() { SecureZeroMemory(bytes.data(), bytes.size()); }
  } storage;
  char* input = storage.bytes.data();
  const DWORD input_limit = static_cast<DWORD>(storage.bytes.size());
#else
  char input[kMaxMessage]{};
  constexpr DWORD input_limit = kMaxMessage;
#endif
  DWORD count = 0;
  if (Transfer(pipe, false, input, input_limit, count, stop) != ERROR_SUCCESS ||
      count == 0 || count > input_limit) return;
#if defined(MOONROAD_PROFILE_SMOKE)
  if (count > kMaxMessage && !IsProfileRequest(std::string_view(input, count))
#ifdef MOONROAD_SERVICE_CANDIDATE
      && !IsAsyncProfile(std::string_view(input, count))
#endif
      ) return;
#endif
  // ERROR_MORE_DATA and stalled clients are disconnected without a reply.
  SessionIdentity identity{};
#ifdef MOONROAD_IPC_SMOKE
  if (!ReadInteractiveIdentity(pipe, identity, allowed_sid)) return;
#ifdef MOONROAD_PROFILE_SMOKE
#ifdef MOONROAD_LIVE_SMOKE
  const auto reply = live.Dispatch(identity, std::string_view(input, count), GetTickCount64());
#elif defined(MOONROAD_CORE_SMOKE)
  const auto reply = DispatchCoreSmoke(owner, identity, std::string_view(input, count),
      GetTickCount64(), [stop](std::string_view config) {
        return VerifyAndTestProfile(config, stop);
      });
#else
  const auto reply = DispatchProfileSmoke(owner, identity, std::string_view(input, count), GetTickCount64());
#endif
#else
  const auto reply = DispatchSmoke(owner, identity, std::string_view(input, count), GetTickCount64());
#endif
#else
  if (!ReadInteractiveIdentity(pipe, identity)) return;
  const auto reply = owner.Dispatch(identity, std::string_view(input, count), GetTickCount64());
#endif
  char output[kMaxMessage]{};
  if (reply.size() > sizeof(output)) return;
  std::memcpy(output, reply.data(), reply.size());
  if (Transfer(pipe, true, output, static_cast<DWORD>(reply.size()), count, stop)
          != ERROR_SUCCESS || count != reply.size()) return;
  // Wait for client close after reading the reply. Do not use FlushFileBuffers:
  // a client which never reads could block service shutdown indefinitely.
  // A second message is not processed; the connection is always single-use.
  Transfer(pipe, false, input, kMaxMessage, count, stop);
}
}  // namespace

#ifdef MOONROAD_IPC_SMOKE
HANDLE CreateEndpoint(PSID allowed_sid) {
  if (!IsValidSid(allowed_sid)) { SetLastError(ERROR_INVALID_SID); return INVALID_HANDLE_VALUE; }
  LPWSTR canonical = nullptr;
  if (!ConvertSidToStringSidW(allowed_sid, &canonical)) return INVALID_HANDLE_VALUE;
  const std::wstring sddl = std::wstring(L"O:SYD:P(A;;GA;;;SY)(A;;0x00100083;;;") + canonical + L")";
  LocalFree(canonical);
#else
HANDLE CreateEndpoint() {
#endif
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  // Interactive users: read/write data, read attributes, synchronize ONLY.
  // Do not grant GENERIC_WRITE/FILE_APPEND_DATA (FILE_CREATE_PIPE_INSTANCE).
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
#ifdef MOONROAD_IPC_SMOKE
          sddl.c_str(),
#else
          L"D:P(A;;GA;;;SY)(A;;GA;;;LS)(A;;GA;;;BA)(A;;0x00100083;;;IU)",
#endif
          SDDL_REVISION_1, &descriptor, nullptr)) return INVALID_HANDLE_VALUE;
  SECURITY_ATTRIBUTES attributes{static_cast<DWORD>(sizeof(SECURITY_ATTRIBUTES)), descriptor, FALSE};
  HANDLE pipe = CreateNamedPipeW(kPipeName,
      PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED | FILE_FLAG_FIRST_PIPE_INSTANCE,
      PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
      1, 4096, 4096, 0, &attributes);
  const DWORD error = pipe == INVALID_HANDLE_VALUE ? GetLastError() : ERROR_SUCCESS;
  LocalFree(descriptor);
  SetLastError(error);
  return pipe;
}

DWORD Serve(HANDLE pipe, HANDLE stop
#ifdef MOONROAD_IPC_SMOKE
    , PSID allowed_sid
#endif
    ) {
#ifdef MOONROAD_LIVE_SMOKE
  PipeLiveController live(stop);
#else
  SessionOwner owner;
#endif
  while (WaitForSingleObject(stop, 0) == WAIT_TIMEOUT) {
#ifdef MOONROAD_LIVE_SMOKE
    live.Tick();
#endif
    const DWORD error = Accept(pipe, stop
#ifdef MOONROAD_LIVE_SMOKE
        , live
#endif
        );
    if (WaitForSingleObject(stop, 0) == WAIT_OBJECT_0) break;
    if (error == ERROR_SUCCESS) {
#ifdef MOONROAD_LIVE_SMOKE
      Exchange(pipe, stop, live, allowed_sid);
#elif defined(MOONROAD_IPC_SMOKE)
      Exchange(pipe, stop, owner, allowed_sid);
#else
      Exchange(pipe, stop, owner);
#endif
    } else if (
#ifdef MOONROAD_LIVE_SMOKE
               error != ERROR_TIMEOUT &&
#endif
               error != ERROR_NO_DATA && error != ERROR_BROKEN_PIPE &&
               error != ERROR_PIPE_NOT_CONNECTED) {
      return error;
    }
    // Keep this same instance alive across requests to prevent name takeover.
    if (!DisconnectNamedPipe(pipe)) {
      const DWORD disconnect_error = GetLastError();
      if (disconnect_error != ERROR_PIPE_NOT_CONNECTED) return disconnect_error;
    }
  }
#ifdef MOONROAD_LIVE_SMOKE
  return live.Shutdown();
#else
  return ERROR_SUCCESS;
#endif
}
}  // namespace moonroad
