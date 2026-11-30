// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <windows.h>
#include <string_view>

namespace moonroad {
// Fixed-mode process supervisor. Fixture modes are disabled in the service.
// Each mode selects a fixed executable, argument list and small stdin payload.
enum class ProcessMode { FixtureExit, FixtureWait, XrayConfigTest, XrayTunProbe, XrayProfileTest, XrayLiveProfile };
class ProcessJob final {
 public:
  ProcessJob() = default;
  ~ProcessJob();
  ProcessJob(const ProcessJob&) = delete;
  ProcessJob& operator=(const ProcessJob&) = delete;
  DWORD Start(ProcessMode mode, std::string_view config = {}, HANDLE stop = nullptr);
  bool HasProcess() const { return process_ != nullptr; }
  DWORD Wait(DWORD timeout_ms, DWORD& exit_code) const;
  DWORD Stop(DWORD timeout_ms);
#if defined(MOONROAD_SYSTEM_SMOKE) || defined(MOONROAD_LIVE_SMOKE)
  // Test-only: signal only the child group in our isolated console.
  DWORD RequestGracefulStop(DWORD timeout_ms, DWORD& exit_code) const;
#endif
 private:
  HANDLE job_ = nullptr;
  HANDLE process_ = nullptr;
#if defined(MOONROAD_SYSTEM_SMOKE) || defined(MOONROAD_LIVE_SMOKE)
  bool owns_console_ = false;
#endif
};
inline constexpr char kFixtureInput[] = "MoonRoad WS04 stdin fixture\n";
}  // namespace moonroad
