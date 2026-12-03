// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <cstdint>
namespace moonroad {
// The production UI polls STATUS every three seconds, including in the tray.
// A lost UI/IPC connection expires its authenticated logon-session lease.
// This does not grant ownership and never touches a foreign process.
class ClientActivityLease {
 public:
  static constexpr std::uint64_t kTimeoutMs = 60000;
  void Start(std::uint64_t now) { active_ = true; last_ = now; }
  void Clear() { active_ = false; last_ = 0; }
  bool Expired(std::uint64_t now) const {
    return active_ && (now < last_ || now - last_ >= kTimeoutMs);
  }
  void Observe(std::uint64_t now, bool owner) {
    if (owner && active_ && !Expired(now)) last_ = now;
  }
 private:
  bool active_ = false;
  std::uint64_t last_ = 0;
};
// Foreign overlap blocks a new connection, not proof of our cleanup.
// A branded residual or overlap on an unidentified interface is ambiguous.
struct NetworkConflictEvidence {
  bool branded = false;
  bool unidentified_overlap = false;
  bool foreign_overlap = false;
  void RecordOverlap(bool known_foreign) {
    if (known_foreign) foreign_overlap = true;
    else unidentified_overlap = true;
  }
  bool BlocksCleanup() const { return branded || unidentified_overlap; }
  bool BlocksConnect() const { return BlocksCleanup() || foreign_overlap; }
};
// A Windows interface LUID can be reused. Accept a different, non-branded
// interface only during cleanup of a verified old identity whose device is
// confirmed absent. All other identity mismatches remain ambiguous.
inline bool MayRecognizeReusedLuid(bool cleanup, bool verified,
    bool same_luid, bool same_guid, bool branded, bool new_guid_valid,
    bool old_device_absent) {
  return cleanup && verified && same_luid && !same_guid && !branded &&
      new_guid_valid && old_device_absent;
}
// A retained MIB row is not an active tunnel if its exact identity was
// verified during the stopped session, it cannot pass traffic, its PnP
// device is absent and every observed own resource is gone. This is a
// read-only cleanup exception, NOT authorization to create a new adapter.
// Never use this for an untracked alias or after a failed network snapshot.
inline bool MayAcceptInactiveRow(bool verified, bool exact_identity,
    bool down_or_not_present, bool device_absent, bool no_routes,
    bool no_addresses, bool no_dns, bool no_conflict) {
  return verified && exact_identity && down_or_not_present && device_absent &&
      no_routes && no_addresses && no_dns && no_conflict;
}
// A pinned session can be stopped only by its authenticated owner. An
// unpinned error may be retried only when no job or baseline is retained.
inline bool MayRetryCleanup(bool pinned, bool same_owner, bool has_job,
                            bool has_baseline) {
  return pinned ? same_owner : !has_job && !has_baseline;
}
// Two consecutive clean observations are required. An observed difference
// outside the tracked adapter is a warning, not proof of its origin.
class CleanupEvidence {
 public:
  void Reset() { stable_ = 0; changed_ = false; }
  bool Record(bool clean, bool changed = false) {
    if (!clean) { Reset(); return false; }
    changed_ = changed_ || changed;
    if (stable_ < 2) ++stable_;
    return stable_ == 2;
  }
  bool BaselineChanged() const { return changed_; }
 private:
  unsigned stable_ = 0;
  bool changed_ = false;
};

// Serialized, monotonic retry schedule. A single success never clears Error.
class RecoveryPolicy {
 public:
  static constexpr std::uint64_t kIntervalMs = 2000;
  static constexpr std::uint64_t kQuickIntervalMs = 500;
  static constexpr std::uint64_t kQuickWindowMs = 8000;
  void Reset(std::uint64_t now) { started_ = last_ = now; evidence_.Reset(); }
  bool BeginSample(std::uint64_t now) {
    if (now < last_) { Reset(now); return false; }
    const auto interval = now - started_ <= kQuickWindowMs ? kQuickIntervalMs : kIntervalMs;
    if (now - last_ < interval) return false;
    last_ = now;
    return true;
  }
  bool Record(bool clean, bool changed = false) {
    return evidence_.Record(clean, changed);
  }
  bool BaselineChanged() const { return evidence_.BaselineChanged(); }
 private:
  std::uint64_t started_ = 0, last_ = 0;
  CleanupEvidence evidence_;
};
}
