// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
namespace novalink {
// Fixed adapter-only smoke test. Call only while verified core handles are held.
DWORD ProbeTunAdapter();
}
