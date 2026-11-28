// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "session_owner.h"
#include "config_policy.h"

namespace novalink {
// No caller-controlled profile values. No network, process, file or registry I/O.
inline std::string_view DispatchSmoke(SessionOwner& owner, const SessionIdentity& id,
    std::string_view request, std::uint64_t now) {
  if (!id.valid()) return "ERR ACCESS\n";
  if (request != "VALIDATE 1 TLS\n" && request != "VALIDATE 1 BAD\n")
    return owner.Dispatch(id, request, now);
  if (owner.Dispatch(id, "OWNER 1\n", now) != "OK OWNER 1 SELF\n") return "ERR OWNER\n";
  ConnectionParameters p;
  p.address = "example.com";
  p.uuid = "00000000-0000-4000-8000-000000000001";
  p.port = request == "VALIDATE 1 BAD\n" ? 0U : 443U;
  p.security = "tls";
  std::string json;
  // Never launch Xray or return/log the generated JSON.
  const char* error = BuildConnectionConfig(p, json);
  return error || json.empty() ? "ERR CONFIG\n" : "OK VALIDATE 1\n";
}
}  // namespace novalink
