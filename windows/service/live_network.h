// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
#include <map>
#include <string>
#include <vector>
#include "config_policy.h"
namespace moonroad {
// Read-only observations. Never delete interfaces, routes or WFP objects.
struct LiveNetwork {
  using Dns = std::map<ULONGLONG, std::vector<std::string>>;
  ULONGLONG luid = 0;
  GUID guid{};
  Dns baseline, baseline_routes, baseline_addresses;
  ConnectionRoutePlan plan;
  bool baseline_set = false;
  bool identity_verified = false;
  // Set only by a complete clean observation after the owned process stopped.
  bool cleanup_retained_row = false;
  struct RetiredIdentity {
    ULONGLONG luid = 0;
    GUID guid{};
  };
  // Only service-retained, already confirmed inert identities are eligible.
  bool restarting_retired = false;
  // Numeric evidence from the most recent observation only. No raw identifiers.
  DWORD identity_conflict = 0;
  DWORD Preflight(const RetiredIdentity* retired = nullptr);
  // Read-only idle evidence; no new baseline and no adoption of unknown devices.
  // A retired identity is issued only after two clean cleanup observations
  // and kept in service memory, never supplied by IPC or adopted by alias.
  static DWORD CheckIdle(const RetiredIdentity* retired = nullptr,
      bool* retained_row = nullptr);
  // With a warning output, production cleanup may accept a complete
  // read-only observation of absent own resources despite baseline drift.
  // All API failures and ambiguous own resources remain errors.
  // Numeric reason bits, no addresses or profile data. Valid on cleanup only.
  enum CleanupReason : DWORD {
    AdapterPresent = 1, PnpPresentOrUnknown = 2, RoutesRemain = 4,
    AddressesRemain = 8, DnsRemain = 16, Conflict = 32, SnapshotFailure = 64,
    AdapterNotConfirmedDown = 256, AdapterIdentityUnverified = 512
  };
  DWORD Observe(bool active, bool* baseline_changed = nullptr,
      DWORD* cleanup_reason = nullptr);
  DWORD Traffic(ULONGLONG& rx, ULONGLONG& tx) const;
};
}
