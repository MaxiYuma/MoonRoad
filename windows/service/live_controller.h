// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "session_owner.h"
#include "process_job.h"
#include "live_network.h"
#include "recovery_policy.h"
#include <memory>
namespace moonroad {
class LiveController {
 public:
  explicit LiveController(HANDLE stop) : stop_(stop) {}
  ~LiveController();
  std::string Dispatch(const SessionIdentity& id, std::string_view request, std::uint64_t now);
  void Tick();
  DWORD Shutdown();
 private:
  enum class State { Disconnected, Connecting, Connected, Disconnecting, Error };
  DWORD Connect(std::string_view requested = {});
  DWORD Cleanup(bool interactive = false);
  DWORD StopOwnedJob(DWORD timeout_ms);
  void MarkDisconnected(bool baseline_changed);
  void RetryCleanup(ULONGLONG now);
  const char* Status() const;
  State state_ = State::Disconnected;
  HANDLE stop_;
  SessionOwner reservation_;
  SessionIdentity pinned_{};
  std::unique_ptr<ProcessJob> job_;
  LiveNetwork network_;
  ULONGLONG deadline_ = 0;
  DWORD error_ = 0;
  bool baseline_changed_ = false;
  unsigned unhealthy_ = 0;
  RecoveryPolicy recovery_;
#ifdef MOONROAD_SERVICE_CANDIDATE
  // Retain the last cleanup report after success until the next connection.
  ULONGLONG cleanup_started_ = 0;
  DWORD graceful_ms_ = 0, stop_ms_ = 0, cleanup_ms_ = 0;
  DWORD last_cleanup_error_ = 0, last_cleanup_reason_ = 0;
  bool cleanup_report_ = false;
  ULONGLONG connect_started_ = 0;
  DWORD preflight_ms_ = 0, launch_ms_ = 0, ready_ms_ = 0, connect_ms_ = 0, connect_error_ = 0;
  bool connect_report_ = false;
  DWORD last_active_observation_ = ERROR_SUCCESS;
  std::string ConnectReport() const;
  DWORD FinishConnect(DWORD error);
  void RecordCleanup(DWORD error, DWORD reason);
  std::string CleanupReport() const;
#endif
#ifdef MOONROAD_SERVICE_CANDIDATE
  ClientActivityLease client_activity_;
  // Separate from the active baseline and reservation. Never persisted.
  LiveNetwork::RetiredIdentity retired_{};
  DWORD CheckIdle();
  DWORD CheckReady(LiveNetwork& target, bool* retired_pending = nullptr);
#endif
  ULONGLONG last_observed_ = 0;
  bool idle_checked_ = false;
  ULONGLONG idle_checked_at_ = 0;
};
}
