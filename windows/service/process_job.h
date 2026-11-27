// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>

namespace novalink {
// WS-04a: development-only process supervisor; never linked into the service.
// Each mode selects a fixed executable, argument list and small stdin payload.
enum class ProcessMode { FixtureExit, FixtureWait, XrayConfigTest };
class ProcessJob final {
 public:
  ProcessJob() = default;
  ~ProcessJob();
  ProcessJob(const ProcessJob&) = delete;
  ProcessJob& operator=(const ProcessJob&) = delete;
  DWORD Start(ProcessMode mode);
  DWORD Wait(DWORD timeout_ms, DWORD& exit_code) const;
  DWORD Stop(DWORD timeout_ms);
 private:
  HANDLE job_ = nullptr;
  HANDLE process_ = nullptr;
};
inline constexpr char kFixtureInput[] = "NovaLink WS04 stdin fixture\n";
}  // namespace novalink
