// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <string>
#include <vector>

namespace moonroad {
// Typed internal input, not a wire format. No executable, file, command,
// listener, DNS, adapter or arbitrary JSON fields are accepted.
struct ConnectionParameters {
  std::string address, uuid;
  unsigned int port = 0;
  std::string security, transport = "tcp", flow;
  std::string sni, fingerprint, public_key, short_id, spider_x;
  std::vector<std::string> alpn;
  std::string path, host, xhttp_mode;
  std::string split_mode = "full";
  std::vector<std::string> addresses, domains;
};
// Returns a static, non-sensitive error code on failure, nullptr on success.
// Output is always cleared on failure. Internal-only until IPC/auth review.
struct ConnectionRoutePlan {
  bool selective = false;
  std::vector<std::string> prefixes;
};
const char* BuildConnectionConfig(const ConnectionParameters& input,
                                  std::string& output,
                                  ConnectionRoutePlan* plan = nullptr);
}  // namespace moonroad
