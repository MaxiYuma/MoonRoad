// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "config_policy.h"
#include <cstdint>
#include <string_view>

namespace moonroad {
// One message-mode pipe request: magic, LE32 port, 14 length-prefixed strings,
// then three LE32-counted lists of length-prefixed strings. No implicit defaults.
inline constexpr std::string_view kProfileMagic = "PROFILE 1\n";
inline constexpr std::uint32_t kProfileMaxMessage = 3U * 1024U * 1024U;
inline bool IsProfileRequest(std::string_view request) {
  return request.substr(0, kProfileMagic.size()) == kProfileMagic;
}
// On failure output is reset. No arbitrary JSON, filesystem or network access.
bool DecodeProfile(std::string_view request, ConnectionParameters& output);
// Used by the synthetic test client. No real profile input in this executable.
std::string EncodeProfile(const ConnectionParameters& input);
}  // namespace moonroad
