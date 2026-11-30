// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <array>
#include <cstdint>
#include <string_view>
#include "protocol.h"

namespace moonroad {
// Constructed only from a verified Windows token. No identity data on wire.
struct SessionIdentity {
  std::array<std::uint8_t, 68> sid{};
  std::uint32_t sid_size = 0;
  std::uint32_t logon_low = 0;
  std::int32_t logon_high = 0;
  std::uint32_t session = 0;

  bool valid() const {
    return sid_size >= 8 && sid_size <= sid.size() && session != 0 &&
           (logon_low != 0 || logon_high != 0);
  }
  bool same(const SessionIdentity& other) const {
    return valid() && other.valid() && sid_size == other.sid_size &&
           sid == other.sid && logon_low == other.logon_low &&
           logon_high == other.logon_high && session == other.session;
  }
};

// Single-threaded test reservation. No network operation or privilege granted.
// The clock is monotonic; expiration never extends from OWNER or failed claims.
class SessionOwner {
 public:
  static constexpr std::uint64_t kLeaseMs = 60000;
  std::string_view Dispatch(const SessionIdentity& caller,
                            std::string_view request, std::uint64_t now) {
    if (!caller.valid()) return "ERR ACCESS\n";
    if (held_ && (now < claimed_ || now - claimed_ >= kLeaseMs)) Clear();
    if (request == "OWNER 1\n") {
      if (!held_) return "OK OWNER 1 FREE\n";
      return owner_.same(caller) ? "OK OWNER 1 SELF\n" : "OK OWNER 1 OTHER\n";
    }
    if (request == "CLAIM 1\n") {
      if (held_ && !owner_.same(caller)) return "ERR OWNER\n";
      owner_ = caller;
      claimed_ = now;
      held_ = true;
      return "OK CLAIM 1\n";
    }
    if (request == "RELEASE 1\n") {
      if (!held_ || !owner_.same(caller)) return "ERR OWNER\n";
      Clear();
      return "OK RELEASE 1\n";
    }
    return Reply(request);  // CONNECT, DISCONNECT, arbitrary payloads still denied.
  }
 private:
  void Clear() { owner_ = {}; claimed_ = 0; held_ = false; }
  SessionIdentity owner_{};
  std::uint64_t claimed_ = 0;
  bool held_ = false;
};
}  // namespace moonroad
