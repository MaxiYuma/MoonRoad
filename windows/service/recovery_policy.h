// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <cstdint>
namespace moonroad {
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
  void Reset(std::uint64_t now) { last_ = now; evidence_.Reset(); }
  bool BeginSample(std::uint64_t now) {
    if (now < last_) { Reset(now); return false; }
    if (now - last_ < kIntervalMs) return false;
    last_ = now;
    return true;
  }
  bool Record(bool clean, bool changed = false) {
    return evidence_.Record(clean, changed);
  }
  bool BaselineChanged() const { return evidence_.BaselineChanged(); }
 private:
  std::uint64_t last_ = 0;
  CleanupEvidence evidence_;
};
}
