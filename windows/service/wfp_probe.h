// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
#include <string>
namespace novalink {
// Only from the verified SYSTEM smoke test after TUN cleanup.
DWORD ProbeWfp(std::string& report);
}
