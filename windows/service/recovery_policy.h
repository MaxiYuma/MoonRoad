// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <cstdint>
namespace novalink {
// Serialized, monotonic retry schedule. Two consecutive successful samples
// are required; a single success or any failure never clears Error.
class RecoveryPolicy {
 public:
  static constexpr std::uint64_t kIntervalMs = 2000;
  void Reset(std::uint64_t now) { last_ = now; stable_ = 0; }
  bool BeginSample(std::uint64_t now) {
    if (now < last_) { Reset(now); return false; }
    if (now - last_ < kIntervalMs) return false;
    last_ = now;
    return true;
  }
  bool Record(bool clean) {
    if (!clean) { stable_ = 0; return false; }
    if (stable_ < 2) ++stable_;
    return stable_ == 2;
  }
 private:
  std::uint64_t last_ = 0;
  unsigned stable_ = 0;
};
}
