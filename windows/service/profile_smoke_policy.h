// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "ipc_smoke_policy.h"
#include "profile_wire.h"

namespace novalink {
// No privileged action, no persistent state, no profile returned or logged.
inline std::string_view DispatchProfileSmoke(SessionOwner& owner, const SessionIdentity& id,
    std::string_view request, std::uint64_t now) {
  if (!id.valid()) return "ERR ACCESS\n";
  if (!IsProfileRequest(request)) return DispatchSmoke(owner, id, request, now);
  if (owner.Dispatch(id, "OWNER 1\n", now) != "OK OWNER 1 SELF\n") return "ERR OWNER\n";
  ConnectionParameters p;
  if (!DecodeProfile(request, p)) return "ERR FORMAT\n";
  std::string json;
  const char* error = BuildConnectionConfig(p, json);
  return error || json.empty() ? "ERR CONFIG\n" : "OK PROFILE 1\n";
}
}  // namespace novalink
