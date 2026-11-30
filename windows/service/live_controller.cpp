// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "live_controller.h"
#include "xray_controller.h"
#include "profile_wire.h"
#ifdef MOONROAD_SERVICE_CANDIDATE
#include "pipe_io.h"
#include <wtsapi32.h>
#include <cstring>
#endif
namespace moonroad {
namespace {
std::string Failure(DWORD error) { return "ERR LIVE " + std::to_string(error) + "\n"; }
#ifdef MOONROAD_SERVICE_CANDIDATE
// A session number alone can be reused after logoff. Match SID and logon LUID.
// Fail closed if Windows cannot establish the interactive owner's identity.
bool OwnerPresent(const SessionIdentity& owner) {
  if (!owner.valid()) return false;
  HANDLE raw = nullptr;
  if (!WTSQueryUserToken(owner.session, &raw)) return false;
  Handle token(raw);
  alignas(TOKEN_USER) BYTE user[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE]{};
  TOKEN_STATISTICS stats{};
  DWORD returned = 0;
  if (!GetTokenInformation(token.get(), TokenUser, user, static_cast<DWORD>(sizeof(user)), &returned) ||
      !GetTokenInformation(token.get(), TokenStatistics, &stats, sizeof(stats), &returned)) return false;
  const PSID sid = reinterpret_cast<const TOKEN_USER*>(user)->User.Sid;
  return IsValidSid(sid) && GetLengthSid(sid) == owner.sid_size &&
      std::memcmp(sid, owner.sid.data(), owner.sid_size) == 0 &&
      stats.AuthenticationId.LowPart == owner.logon_low &&
      stats.AuthenticationId.HighPart == owner.logon_high;
}
#endif
}
LiveController::~LiveController() { if (job_) Shutdown(); }
const char* LiveController::Status() const {
  switch (state_) {
    case State::Disconnected: return baseline_changed_ ? "OK STATUS 1 DISCONNECTED CHANGED\n"
        : "OK STATUS 1 DISCONNECTED\n";
    case State::Connecting: return "OK STATUS 1 CONNECTING\n";
    case State::Connected: return "OK STATUS 1 CONNECTED\n";
    case State::Disconnecting: return "OK STATUS 1 DISCONNECTING\n";
    default: return "OK STATUS 1 ERROR\n";
  }
}
DWORD LiveController::Connect(std::string_view requested) {
  state_ = State::Connecting;
  // Strict preflight: wait for the previous MIB row to disappear only via
  // an explicit retry from the caller. No reuse or deletion of devices.
  DWORD error = network_.Preflight();
  if (error) { state_ = State::Disconnected; pinned_ = {}; return error; }
  baseline_changed_ = false;
  job_ = std::make_unique<ProcessJob>();
  error = StartLiveProfile(*job_, stop_, requested, network_.plan);
  if (!error) {
    const ULONGLONG end = GetTickCount64() + 30000;
    unsigned stable = 0;
    while (GetTickCount64() < end && WaitForSingleObject(stop_, 0) == WAIT_TIMEOUT) {
      DWORD exit = 0;
      if (job_->Wait(0, exit) != ERROR_TIMEOUT) { error = ERROR_PROCESS_ABORTED; break; }
      const DWORD observed = network_.Observe(true);
      if (!observed) { if (++stable >= 2) { state_ = State::Connected; unhealthy_ = 0; last_observed_ = 0; deadline_ = GetTickCount64() + 300000; return ERROR_SUCCESS; } }
      else if (observed == ERROR_NOT_READY) stable = 0;
      else { error = observed; break; }
      WaitForSingleObject(stop_, 500);
    }
    if (!error) error = ERROR_TIMEOUT;
  }
  const DWORD cleanup = Cleanup();
  return cleanup ? cleanup : error;
}
// Keep the process handle when exit is not confirmed. Closing the job requests
// termination, but a timed-out wait is not proof that the child has exited.
DWORD LiveController::StopOwnedJob(DWORD timeout_ms) {
  if (!job_) return ERROR_SUCCESS;
  if (!job_->HasProcess()) { job_.reset(); return ERROR_SUCCESS; }
  const DWORD stopped = job_->Stop(timeout_ms);
  if (!stopped) job_.reset();
  return stopped;
}
void LiveController::MarkDisconnected(bool baseline_changed) {
  baseline_changed_ = baseline_changed;
  error_ = ERROR_SUCCESS;
  state_ = State::Disconnected;
  pinned_ = {};
  reservation_ = SessionOwner{};
  recovery_.Reset(GetTickCount64());
}
DWORD LiveController::Cleanup() {
  state_ = State::Disconnecting;
  if (job_) {
    // Capture identity even if startup failed, then target only our child.
    if (network_.baseline_set) (void)network_.Observe(true);
    DWORD exit = 0;
    const DWORD wait = job_->Wait(0, exit);
    if (wait == ERROR_TIMEOUT) (void)job_->RequestGracefulStop(5000, exit);
  }
  const DWORD process_error = StopOwnedJob(3000);
  DWORD cleanup = ERROR_BUSY;
  CleanupEvidence evidence;
  bool confirmed = false;
  if (!process_error) {
    const ULONGLONG end = GetTickCount64() + 20000;
    do {
      bool changed = false;
      cleanup = network_.Observe(false, &changed);
      confirmed = evidence.Record(cleanup == ERROR_SUCCESS, changed);
      if (confirmed) break;
      Sleep(500);
    } while (GetTickCount64() < end);
    if (!confirmed && !cleanup) cleanup = ERROR_BUSY;
  }
  error_ = process_error ? process_error : cleanup;
  if (error_) {
    state_ = State::Error;
    recovery_.Reset(GetTickCount64());
    return error_;
  }
  MarkDisconnected(evidence.BaselineChanged());
  return ERROR_SUCCESS;
}
void LiveController::RetryCleanup(ULONGLONG now) {
  // Only the service's own tracked process may be stopped; network checks
  // remain read-only. No baseline reset, no route/DNS/adapter deletion.
  if (!recovery_.BeginSample(now)) return;
  const DWORD process_error = StopOwnedJob(0);
  bool changed = false;
  const DWORD observed = process_error ? process_error : network_.Observe(false, &changed);
  if (observed) error_ = observed;
  if (recovery_.Record(observed == ERROR_SUCCESS, changed))
    MarkDisconnected(recovery_.BaselineChanged());
}
void LiveController::Tick() {
#ifdef MOONROAD_SERVICE_CANDIDATE
  if (state_ == State::Error) {
    RetryCleanup(GetTickCount64());
    return;
  }
#endif
  if (state_ != State::Connected) return;
  DWORD exit = 0;
  const ULONGLONG now = GetTickCount64();
  if (now - last_observed_ >= 1000) {
    last_observed_ = now;
    unhealthy_ = network_.Observe(true) ? unhealthy_ + 1 : 0;
#ifdef MOONROAD_SERVICE_CANDIDATE
    if (!OwnerPresent(pinned_)) { (void)Cleanup(); return; }
#endif
  }
  const DWORD reason = !job_ || job_->Wait(0, exit) != ERROR_TIMEOUT ? ERROR_PROCESS_ABORTED :
#ifndef MOONROAD_SERVICE_CANDIDATE
      now >= deadline_ ? ERROR_TIMEOUT :
#endif
      unhealthy_ >= 2 ? ERROR_NOT_READY : ERROR_SUCCESS;
  if (reason) {
    // A confirmed cleanup already releases ownership and sets Disconnected.
    // An unconfirmed cleanup stays fail-closed in Error; never mask it.
    (void)Cleanup();
  }
}
DWORD LiveController::Shutdown() {
  return job_ ? Cleanup() : error_;
}
std::string LiveController::Dispatch(const SessionIdentity& id, std::string_view request, std::uint64_t now) {
  if (!id.valid()) return "ERR ACCESS\n";
  Tick();
  if (request == "STATUS 1\n") return Status();
  if (request == "HELLO 1\n") return "OK HELLO 1\n";
  if (state_ == State::Error) return Failure(error_);
  if (state_ != State::Disconnected) {
    if (request == "OWNER 1\n") return pinned_.same(id) ? "OK OWNER 1 SELF\n" : "OK OWNER 1 OTHER\n";
    if (!pinned_.same(id)) return "ERR OWNER\n";
#ifdef MOONROAD_SERVICE_CANDIDATE
    if (request == "TRAFFIC 1\n") {
      ULONGLONG rx = 0, tx = 0;
      const DWORD error = network_.Traffic(rx, tx);
      return error ? Failure(error) : "OK TRAFFIC 1 " + std::to_string(rx) + " " + std::to_string(tx) + "\n";
    }
#endif
    if (request == "DISCONNECT 1\n") {
      const DWORD error = Cleanup(); return error ? Failure(error) : "OK DISCONNECT 1\n";
    }
    if (request == "CONNECT 1\n" || IsProfileRequest(request) || request == "CLAIM 1\n" || request == "RELEASE 1\n") return "ERR BUSY\n";
    return "ERR REQUEST\n";
  }
#ifdef MOONROAD_SERVICE_CANDIDATE
  if (request == "CONNECT 1\n") return "ERR REQUEST\n";
#endif
  if (request == "CONNECT 1\n" || IsProfileRequest(request)) {
#ifdef MOONROAD_SERVICE_CANDIDATE
    if (!OwnerPresent(id)) return Failure(ERROR_ACCESS_DENIED);
#endif
    if (reservation_.Dispatch(id, "OWNER 1\n", now) != "OK OWNER 1 SELF\n") return "ERR OWNER\n";
    pinned_ = id;
    const DWORD error = Connect(IsProfileRequest(request) ? request : std::string_view{}); return error ? Failure(error) : "OK CONNECT 1\n";
  }
  if (request == "READY 1\n") {
    LiveNetwork check;
    const DWORD error = check.Preflight();
    return error ? Failure(error) : "OK READY 1\n";
  }
  if (request == "DISCONNECT 1\n") return "ERR STATE\n";
  return std::string(reservation_.Dispatch(id, request, now));
}
}
