// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
namespace novalink {
// Returns INVALID_HANDLE_VALUE on failure and preserves the Win32 error.
#ifdef NOVALINK_IPC_SMOKE
HANDLE CreateEndpoint(PSID allowed_sid);
DWORD Serve(HANDLE pipe, HANDLE stop, PSID allowed_sid);
#else
HANDLE CreateEndpoint();
// Owns no handles; returns when stop is signaled or listening fails.
DWORD Serve(HANDLE pipe, HANDLE stop);
#endif
}  // namespace novalink
