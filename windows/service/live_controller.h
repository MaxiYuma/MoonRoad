// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "session_owner.h"
#include "process_job.h"
#include "live_network.h"
#include "recovery_policy.h"
#include <memory>
namespace novalink {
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
  DWORD Cleanup();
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
  ULONGLONG last_observed_ = 0;
};
}
