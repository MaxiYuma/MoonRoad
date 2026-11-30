// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
#include <string>
namespace moonroad {
// Original isolated DNS WFP probe, retained for regression use.
DWORD ProbeWfp(std::string& report);
// Fixed test-only callback runs while the narrowly scoped filter is active.
using CrashHold = DWORD (*)(void*);
DWORD ProbeCrashWfp(std::string& report, CrashHold hold, void* context);
DWORD ObserveCrashWfp(bool expected_present);
}
