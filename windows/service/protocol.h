// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <string_view>

namespace novalink {
inline constexpr unsigned kMaxMessage = 64;
inline constexpr std::string_view Reply(std::string_view request) {
  if (request == "HELLO 1\n") return "OK HELLO 1\n";
  if (request == "STATUS 1\n") return "OK STATUS 1 RUNNING\n";
  if (request == "HELLO\n" || request == "STATUS\n") return "ERR FORMAT\n";
  // All other input (including versions, arbitrary commands, binary data)
  // is rejected. There is no dispatch to privileged operations.
  return "ERR REQUEST\n";
}
}  // namespace novalink
