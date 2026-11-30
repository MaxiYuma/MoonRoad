// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
namespace moonroad {
// Fixed crash recovery smoke test. Call only while verified core handles are held.
DWORD ProbeTunAdapter();
DWORD ObserveCrashPreflight();
DWORD ObserveCrashNetwork(ULONGLONG luid, const GUID& guid, bool expected_present);
}
