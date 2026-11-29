// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
#include <map>
#include <string>
#include <vector>
#include "config_policy.h"
namespace novalink {
// Read-only observations. Never delete interfaces, routes or WFP objects.
struct LiveNetwork {
  using Dns = std::map<ULONGLONG, std::vector<std::string>>;
  ULONGLONG luid = 0;
  GUID guid{};
  Dns baseline, baseline_routes, baseline_addresses;
  ConnectionRoutePlan plan;
  bool baseline_set = false;
  bool identity_verified = false;
  DWORD Preflight();
  DWORD Observe(bool active);
  DWORD Traffic(ULONGLONG& rx, ULONGLONG& tx) const;
};
}
