// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
#include <string_view>
#ifdef MOONROAD_LIVE_SMOKE
#include "process_job.h"
#include "config_policy.h"
#endif
namespace moonroad {
// WS-05c2b.1: fixed config and DNS self-tests; no client-supplied inputs.
#ifdef MOONROAD_LIVE_SMOKE
DWORD StartLiveProfile(ProcessJob& job, HANDLE stop, std::string_view requested, ConnectionRoutePlan& plan);
#elif defined(MOONROAD_CORE_SMOKE)
DWORD VerifyAndTestProfile(std::string_view config, HANDLE stop);
#else
DWORD VerifyAndTestXray();
#endif
}
