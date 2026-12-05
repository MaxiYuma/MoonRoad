// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#ifdef MOONROAD_SERVICE_CANDIDATE
#include "network_change_wait.h"
#endif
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
// Best-effort Windows Application log. Fixed numeric fields only; no profile,
// SID, adapter name/GUID/LUID, address, route or DNS value. No registry writes.
// This is only called on a failure/unexpected-loss path, after cleanup.
void StabilityEvent(DWORD phase, DWORD error, DWORD identity_bits,
    DWORD cleanup, DWORD cleanup_reason, DWORD elapsed) noexcept {
  try {
    const auto text = L"MOONROAD STABILITY V1 PHASE=" + std::to_wstring(phase) +
        L" ERROR=" + std::to_wstring(error) + L" IDENTITY=" + std::to_wstring(identity_bits) +
        L" CLEANUP=" + std::to_wstring(cleanup) + L" REASON=" + std::to_wstring(cleanup_reason) +
        L" MS=" + std::to_wstring(elapsed);
    HANDLE source = RegisterEventSourceW(nullptr, L"MoonRoad.Service");
    if (!source) return;
    LPCWSTR entries[] = {text.c_str()};
    (void)ReportEventW(source, EVENTLOG_WARNING_TYPE, 0, 1001, nullptr, 1, 0, entries, nullptr);
    (void)DeregisterEventSource(source);
  } catch (...) { /* Diagnostics must not change the result of a network operation. */ }
}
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
#ifdef MOONROAD_SERVICE_CANDIDATE
  cleanup_report_ = false;
  connect_report_ = true;
  connect_started_ = GetTickCount64();
  preflight_ms_ = launch_ms_ = ready_ms_ = connect_ms_ = connect_error_ = 0;
  graceful_ms_ = stop_ms_ = cleanup_ms_ = last_cleanup_error_ = last_cleanup_reason_ = 0;
#endif
  // A fresh launch may proceed past a proven inert retained MIB row. Never
  // attach to a live adapter; the service revalidates the full evidence.
#ifdef MOONROAD_SERVICE_CANDIDATE
  DWORD error = CheckReady(network_);
  preflight_ms_ = TimingMs(connect_started_, GetTickCount64());
#else
  DWORD error = network_.Preflight();
#endif
  if (error) {
    // Preflight failed before a child was created. No baseline is available.
#ifdef MOONROAD_SERVICE_CANDIDATE
    const DWORD identity_bits = network_.identity_conflict;
    const DWORD idle = CheckIdle();
    if (!idle) {
      MarkDisconnected(false);
      StabilityEvent(1, error, identity_bits, 0, 0,
          TimingMs(connect_started_, GetTickCount64()));
      return FinishConnect(error);
    }
    StabilityEvent(1, error, identity_bits, idle, 0,
        TimingMs(connect_started_, GetTickCount64()));
#endif
    error_ = error;
    state_ = State::Error;
    pinned_ = {};
    recovery_.Reset(GetTickCount64());
#ifdef MOONROAD_SERVICE_CANDIDATE
    return FinishConnect(error);
#else
    return error;
#endif
  }
  baseline_changed_ = false;
  job_ = std::make_unique<ProcessJob>();
#ifdef MOONROAD_SERVICE_CANDIDATE
  NetworkChangeWait changes;
  const auto launch_started = GetTickCount64();
#endif
  error = StartLiveProfile(*job_, stop_, requested, network_.plan);
#ifdef MOONROAD_SERVICE_CANDIDATE
  const auto ready_started = GetTickCount64();
  launch_ms_ = TimingMs(launch_started, ready_started);
#endif
  if (!error) {
    const ULONGLONG end = GetTickCount64() + 30000;
    unsigned stable = 0;
#ifdef MOONROAD_SERVICE_CANDIDATE
    RetiredAliasSettle alias_settle;
#endif
    while (GetTickCount64() < end && WaitForSingleObject(stop_, 0) == WAIT_TIMEOUT) {
      DWORD exit = 0;
      if (job_->Wait(0, exit) != ERROR_TIMEOUT) { error = ERROR_PROCESS_ABORTED; break; }
      const DWORD observed = network_.Observe(true);
#ifdef MOONROAD_SERVICE_CANDIDATE
      if (alias_settle.Expired(GetTickCount64(),
          observed == ERROR_NOT_READY ? network_.identity_conflict : 0)) {
        error = ERROR_DUP_NAME; break;
      }
#endif
      if (!observed) { if (++stable >= 2) {
          state_ = State::Connected; unhealthy_ = 0; last_observed_ = 0;
          const ULONGLONG connected_at = GetTickCount64();
          deadline_ = connected_at + 300000;
#ifdef MOONROAD_SERVICE_CANDIDATE
          client_activity_.Start(connected_at);
          last_active_observation_ = ERROR_SUCCESS;
          ready_ms_ = TimingMs(ready_started, connected_at);
          // Do not announce a connection if the owned child exited during
          // the final observation or service shutdown was requested.
          if (job_->Wait(0, exit) != ERROR_TIMEOUT || WaitForSingleObject(stop_, 0) != WAIT_TIMEOUT) {
            error = ERROR_PROCESS_ABORTED; break;
          }
          return FinishConnect(ERROR_SUCCESS);
#else
          return ERROR_SUCCESS;
#endif
        } }
      else if (observed == ERROR_NOT_READY) stable = 0;
      else { error = observed; break; }
#ifdef MOONROAD_SERVICE_CANDIDATE
      changes.Wait(stop_);
#else
      WaitForSingleObject(stop_, 500);
#endif
    }
    if (!error) error = ERROR_TIMEOUT;
  }
#ifdef MOONROAD_SERVICE_CANDIDATE
  ready_ms_ = TimingMs(ready_started, GetTickCount64());
#endif
#ifdef MOONROAD_SERVICE_CANDIDATE
  // Cleanup can reset/re-observe network_, so preserve the failing sample.
  const DWORD identity_bits = network_.identity_conflict;
#endif
  const DWORD cleanup = Cleanup();
#ifdef MOONROAD_SERVICE_CANDIDATE
  StabilityEvent(2, error, identity_bits, cleanup, last_cleanup_reason_,
      TimingMs(connect_started_, GetTickCount64()));
  return FinishConnect(cleanup ? cleanup : error);
#else
  return cleanup ? cleanup : error;
#endif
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
#ifdef MOONROAD_SERVICE_CANDIDATE
  client_activity_.Clear();
#endif
  baseline_changed_ = baseline_changed;
  error_ = ERROR_SUCCESS;
  state_ = State::Disconnected;
  pinned_ = {};
  reservation_ = SessionOwner{};
#ifdef MOONROAD_SERVICE_CANDIDATE
  // Cleanup invokes this only after two clean samples. A preflight failure
  // has no active baseline and must not overwrite previously retained proof.
  if (network_.baseline_set) {
    retired_ = {};
    if (network_.cleanup_retained_row && network_.identity_verified && network_.luid) {
      retired_.luid = network_.luid;
      retired_.guid = network_.guid;
    }
  }
  network_ = {};
  idle_checked_ = false;
#endif
  recovery_.Reset(GetTickCount64());
}
#ifdef MOONROAD_SERVICE_CANDIDATE
DWORD LiveController::CheckIdle() {
  if (!retired_.luid) return LiveNetwork::CheckIdle();
  bool retained_row = false;
  const DWORD error = LiveNetwork::CheckIdle(&retired_, &retained_row);
  if (!error && !retained_row) retired_ = {};
  return error;
}
DWORD LiveController::CheckReady(LiveNetwork& target, bool* retired_pending) {
  if (retired_pending) *retired_pending = false;
  target = {};
  if (retired_.luid) {
    const DWORD error = CheckIdle();
    if (error) return error;
    // The prior device and all resources must remain absent. A fresh
    // Xray launch can be attempted even if the exact inert MIB row remains.
    // Revalidate at actual CONNECT, not merely the earlier READY request.
    if (retired_.luid) {
      const DWORD fresh = target.Preflight(&retired_);
      if (fresh && retired_pending) *retired_pending = fresh == ERROR_BUSY;
      return fresh;
    }
  }
  return target.Preflight();
}
namespace {
DWORD BoundedElapsed(ULONGLONG begin) {
  const auto elapsed = GetTickCount64() - begin;
  return static_cast<DWORD>(elapsed > 999999 ? 999999 : elapsed);
}
}
DWORD LiveController::FinishConnect(DWORD error) {
  connect_ms_ = TimingMs(connect_started_, GetTickCount64());
  connect_error_ = error;
  return error;
}
std::string LiveController::ConnectReport() const {
  if (!connect_report_) return "OK TIMING 1 NONE\n";
  return "OK TIMING 1 " + std::to_string(preflight_ms_) + " " +
      std::to_string(launch_ms_) + " " + std::to_string(ready_ms_) + " " +
      std::to_string(connect_ms_) + " " + std::to_string(connect_error_) + "\n";
}
void LiveController::RecordCleanup(DWORD error, DWORD reason) {
  if (!cleanup_report_) return;
  cleanup_ms_ = BoundedElapsed(cleanup_started_);
  if (error) { last_cleanup_error_ = error; last_cleanup_reason_ = reason; }
}
std::string LiveController::CleanupReport() const {
  if (!cleanup_report_) return "OK RECOVERY 1 NONE\n";
  // Bounded numeric reply fits the existing 64-byte IPC message limit.
  return "OK RECOVERY 1 " + std::to_string(graceful_ms_) + " " +
      std::to_string(stop_ms_) + " " + std::to_string(cleanup_ms_) + " " +
      std::to_string(last_cleanup_error_) + " " + std::to_string(last_cleanup_reason_) + "\n";
}
#endif
DWORD LiveController::Cleanup(bool interactive) {
#ifndef MOONROAD_SERVICE_CANDIDATE
  (void)interactive;
#endif
  state_ = State::Disconnecting;
#ifdef MOONROAD_SERVICE_CANDIDATE
  cleanup_started_ = GetTickCount64();
  cleanup_report_ = true;
  graceful_ms_ = stop_ms_ = cleanup_ms_ = last_cleanup_error_ = last_cleanup_reason_ = 0;
  const auto grace_started = GetTickCount64();
#endif
  if (job_) {
    // Capture identity even if startup failed, then target only our child.
#ifdef MOONROAD_SERVICE_CANDIDATE
    // Already verified identity is retained; don't take a full active
    // network snapshot again before stopping an established owned job.
    if (network_.baseline_set && (!network_.identity_verified || network_.restarting_retired)) (void)network_.Observe(true);
#else
    if (network_.baseline_set) (void)network_.Observe(true);
#endif
    DWORD exit = 0;
    const DWORD wait = job_->Wait(0, exit);
    if (wait == ERROR_TIMEOUT) {
#ifdef MOONROAD_SERVICE_CANDIDATE
      (void)job_->RequestGracefulStop(interactive ? kInteractiveGraceMs : 5000, exit);
#else
      (void)job_->RequestGracefulStop(5000, exit);
#endif
    }
  }
#ifdef MOONROAD_SERVICE_CANDIDATE
  graceful_ms_ = BoundedElapsed(grace_started);
  const auto stop_started = GetTickCount64();
#endif
  const DWORD process_error = StopOwnedJob(3000);
#ifdef MOONROAD_SERVICE_CANDIDATE
  stop_ms_ = BoundedElapsed(stop_started);
  RecordCleanup(process_error, 128); // tracked process still not confirmed stopped
#endif
  DWORD cleanup = ERROR_BUSY;
  CleanupEvidence evidence;
  bool confirmed = false;
  if (!process_error) {
#ifdef MOONROAD_SERVICE_CANDIDATE
    NetworkChangeWait changes;
#endif
    const ULONGLONG end = GetTickCount64() + 20000;
    do {
      bool changed = false;
#ifdef MOONROAD_SERVICE_CANDIDATE
      // One complete snapshot per observation, including branded residuals
      // and the retained identity. A second untracked snapshot could race
      // Windows device removal. Two clean observations are still required.
      DWORD reason = LiveNetwork::SnapshotFailure;
      cleanup = network_.baseline_set ? network_.Observe(false, &changed, &reason) : CheckIdle();
      RecordCleanup(cleanup, reason);
#else
      cleanup = network_.Observe(false, &changed);
      if (!cleanup) { LiveNetwork idle; cleanup = idle.Preflight(); }
#endif
      confirmed = evidence.Record(cleanup == ERROR_SUCCESS, changed);
      if (confirmed) break;
#ifdef MOONROAD_SERVICE_CANDIDATE
      changes.Wait();
#else
      Sleep(500);
#endif
    } while (GetTickCount64() < end);
    if (!confirmed && !cleanup) cleanup = ERROR_BUSY;
  }
  error_ = process_error ? process_error : cleanup;
#ifdef MOONROAD_SERVICE_CANDIDATE
  // Keep the last actual blocking observation, not a synthetic busy code.
  if (!last_cleanup_error_ && error_) RecordCleanup(error_, 0);
  else RecordCleanup(ERROR_SUCCESS, 0);
#endif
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
  DWORD observed = process_error;
#ifdef MOONROAD_SERVICE_CANDIDATE
  DWORD reason = process_error ? 128 : LiveNetwork::SnapshotFailure;
  if (!observed) observed = network_.baseline_set ? network_.Observe(false, &changed, &reason) : CheckIdle();
  RecordCleanup(observed, reason);
#else
  if (!observed && network_.baseline_set) observed = network_.Observe(false, &changed);
  if (!observed) { LiveNetwork idle; observed = idle.Preflight(); }
#endif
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
#ifdef MOONROAD_SERVICE_CANDIDATE
  if (state_ == State::Disconnected) {
    const ULONGLONG now = GetTickCount64();
    if (!idle_checked_ || now - idle_checked_at_ >= 5000) {
      idle_checked_ = true;
      idle_checked_at_ = now;
      const DWORD observed = CheckIdle();
      if (observed) {
        // Never adopt or delete an unknown adapter. Recover only by a fresh
        // preflight once the conflicting resources disappear.
        network_ = {};
        error_ = observed;
        state_ = State::Error;
        recovery_.Reset(now);
      }
    }
    return;
  }
#endif
  if (state_ != State::Connected) return;
  DWORD exit = 0;
  const ULONGLONG now = GetTickCount64();
#ifdef MOONROAD_SERVICE_CANDIDATE
  if (client_activity_.Expired(now)) {
    const DWORD cleanup = Cleanup();
    StabilityEvent(4, ERROR_TIMEOUT, 0, cleanup, last_cleanup_reason_, cleanup_ms_);
    return;
  }
#endif
  if (now - last_observed_ >= 1000) {
    last_observed_ = now;
    const DWORD observed = network_.Observe(true);
    unhealthy_ = observed ? unhealthy_ + 1 : 0;
#ifdef MOONROAD_SERVICE_CANDIDATE
    last_active_observation_ = observed;
    if (!OwnerPresent(pinned_)) {
      const DWORD identity_bits = network_.identity_conflict;
      const DWORD cleanup = Cleanup();
      StabilityEvent(5, ERROR_ACCESS_DENIED, identity_bits, cleanup,
          last_cleanup_reason_, cleanup_ms_);
      return;
    }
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
#ifdef MOONROAD_SERVICE_CANDIDATE
    const DWORD identity_bits = network_.identity_conflict;
    const DWORD observed = last_active_observation_;
    const DWORD cleanup = Cleanup();
    StabilityEvent(3, reason == ERROR_NOT_READY && observed ? observed : reason,
        identity_bits, cleanup, last_cleanup_reason_, cleanup_ms_);
#else
    (void)Cleanup();
#endif
  }
}
DWORD LiveController::Shutdown() {
  return job_ ? Cleanup() : error_;
}
std::string LiveController::Dispatch(const SessionIdentity& id, std::string_view request, std::uint64_t now) {
  if (!id.valid()) return "ERR ACCESS\n";
  Tick();
  if (request == "STATUS 1\n") {
#ifdef MOONROAD_SERVICE_CANDIDATE
    if (state_ == State::Connected)
      client_activity_.Observe(GetTickCount64(), pinned_.same(id));
#endif
    return Status();
  }
  if (request == "HELLO 1\n") return "OK HELLO 1\n";
#ifdef MOONROAD_SERVICE_CANDIDATE
  // No network mutations and no profile data. Do not expose a live owner's
  // report to a different authenticated session.
  if (request == "TIMING 1\n") {
    if (pinned_.valid() && !pinned_.same(id)) return "ERR OWNER\n";
    return ConnectReport();
  }
  if (request == "RECOVERY 1\n") {
    if (pinned_.valid() && !pinned_.same(id)) return "ERR OWNER\n";
    return CleanupReport();
  }
#endif
#ifdef MOONROAD_SERVICE_CANDIDATE
  if (state_ == State::Error) {
    const bool may_retry = MayRetryCleanup(pinned_.valid(), pinned_.same(id),
        static_cast<bool>(job_), network_.baseline_set);
    if (request == "OWNER 1\n") {
      if (!may_retry) return "OK OWNER 1 OTHER\n";
      return pinned_.valid() ? "OK OWNER 1 SELF\n" : "OK OWNER 1 FREE\n";
    }
    if (request == "DISCONNECT 1\n") {
      if (!may_retry) return "ERR OWNER\n";
      const DWORD error = Cleanup(true);
      return error ? Failure(error) : "OK DISCONNECT 1\n";
    }
    return Failure(error_);
  }
#else
  if (state_ == State::Error) return Failure(error_);
#endif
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
      const DWORD error = Cleanup(true);
#ifdef MOONROAD_SERVICE_CANDIDATE
      if (error) StabilityEvent(6, error, network_.identity_conflict, error,
          last_cleanup_reason_, cleanup_ms_);
#endif
      return error ? Failure(error) : "OK DISCONNECT 1\n";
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
#ifdef MOONROAD_SERVICE_CANDIDATE
    bool retired_pending = false;
    const DWORD error = CheckReady(check, &retired_pending);
#else
    const DWORD error = check.Preflight();
#endif
    if (error) {
#ifdef MOONROAD_SERVICE_CANDIDATE
      // READY must still reject conflicts, but a blocked future connection
      // is not an active or unconfirmed prior session.
      if (!CheckIdle()) return retired_pending ? "ERR RETIRED\n" : Failure(error);
#endif
      network_ = {};
      error_ = error;
      state_ = State::Error;
      recovery_.Reset(GetTickCount64());
      return Failure(error);
    }
    return "OK READY 1\n";
  }
  if (request == "DISCONNECT 1\n") {
#ifdef MOONROAD_SERVICE_CANDIDATE
    // Idempotent idle disconnect: don't clear another caller's reservation.
    const DWORD error = CheckIdle();
    if (!error) return "OK DISCONNECT 1\n";
    network_ = {};
    error_ = error;
    state_ = State::Error;
    recovery_.Reset(GetTickCount64());
    return Failure(error);
#else
    return "ERR STATE\n";
#endif
  }
  return std::string(reservation_.Dispatch(id, request, now));
}
}
