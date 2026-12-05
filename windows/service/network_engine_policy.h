// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <cstdint>
namespace moonroad {
// A short graceful opportunity, followed by the existing isolated Job
// termination path. Completion still requires process and network proof.
// Diagnostic bits, never used to authorize a tunnel or accept a foreign row.
inline constexpr std::uint32_t IdentityConflictBits(bool duplicate_row,
    bool alias_mismatch, bool luid_mismatch, bool guid_mismatch,
    bool reused_and_present, bool restarting_retired) {
  return (duplicate_row ? 1U : 0U) | (alias_mismatch ? 2U : 0U) |
      (luid_mismatch ? 4U : 0U) | (guid_mismatch ? 8U : 0U) |
      (reused_and_present ? 16U : 0U) | (restarting_retired ? 32U : 0U);
}
// An alias is a readiness requirement, not proof of device identity.
// A renamed row is eligible for read-only observation ONLY when its pair
// of identifiers was verified previously. Never authorize a new identity.
inline constexpr bool MayObserveKnownRenamedRow(bool cleanup,
    bool discovering_retired, bool verified, bool same_luid, bool same_guid,
    bool valid_guid, bool duplicate, bool rebound, bool alias_matches) {
  return (cleanup || discovering_retired) && verified && same_luid && same_guid &&
      valid_guid && !duplicate && !rebound && !alias_matches;
}
// Only the specific retired-alias transition gets a small settle window.
// Other errors keep the existing failure path. This is not permission to
// declare a connection ready or to change any adapter settings.
class RetiredAliasSettle {
 public:
  static constexpr std::uint64_t kWindowMs = 1000;
  bool Expired(std::uint64_t now, std::uint32_t bits) {
    // Do not renew the window if the alias flickers or the row vanishes.
    if (bits != IdentityConflictBits(false, true, false, false, false, true)) return false;
    if (!active_) { active_ = true; started_ = now; return false; }
    return now < started_ || now - started_ >= kWindowMs;
  }
 private:
  bool active_ = false;
  std::uint64_t started_ = 0;
};
inline constexpr std::uint32_t kInteractiveGraceMs = 750;
inline constexpr std::uint32_t kSampleFloorMs = 75;
inline constexpr std::uint32_t kSampleFallbackMs = 150;
static_assert(kSampleFloorMs > 0 && kSampleFallbackMs > kSampleFloorMs);
inline constexpr std::uint32_t TimingMs(std::uint64_t begin, std::uint64_t end) {
  return end < begin ? 0 : end - begin > 999999 ? 999999 : static_cast<std::uint32_t>(end - begin);
}
// Restart is a fresh launch, never attaching to a live adapter. All prior
// evidence must still hold immediately before launching the new child.
inline constexpr bool MayStartAfterRetiredRow(bool verified, bool exact_identity,
    bool down, bool pnp_absent, bool no_routes, bool no_addresses,
    bool no_dns, bool no_conflict) {
  return verified && exact_identity && down && pnp_absent && no_routes &&
      no_addresses && no_dns && no_conflict;
}
// A newly created instance with the same deterministic GUID may receive a
// different LUID. The old LUID must be absent and resource-free; do not
// follow a renamed, foreign, or duplicate interface.
inline constexpr bool MayRebindFreshInstance(bool restarting, bool unique_alias,
    bool same_guid, bool old_luid_absent, bool new_luid_valid,
    bool new_up, bool pnp_present, bool old_resources_absent) {
  return restarting && unique_alias && same_guid && old_luid_absent &&
      new_luid_valid && new_up && pnp_present && old_resources_absent;
}
}
