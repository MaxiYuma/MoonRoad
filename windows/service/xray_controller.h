// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
#include <string_view>
namespace novalink {
// WS-05c2b.1: fixed config and DNS self-tests; no client-supplied inputs.
#ifdef NOVALINK_CORE_SMOKE
DWORD VerifyAndTestProfile(std::string_view config, HANDLE stop);
#else
DWORD VerifyAndTestXray();
#endif
}
