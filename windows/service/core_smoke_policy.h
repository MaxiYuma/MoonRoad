// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "profile_smoke_policy.h"
#include "profile_fixtures.h"

namespace moonroad {
// Test-only gate: the verified executable can receive only known synthetic
// fixtures. The generated JSON is never an IPC input and is not returned.
template<class ValidateCore>
std::string DispatchCoreSmoke(SessionOwner& owner, const SessionIdentity& id,
    std::string_view request, std::uint64_t now, ValidateCore validate) {
  if (!id.valid()) return "ERR ACCESS\n";
  if (!IsProfileRequest(request)) return std::string(DispatchProfileSmoke(owner, id, request, now));
  if (owner.Dispatch(id, "OWNER 1\n", now) != "OK OWNER 1 SELF\n") return "ERR OWNER\n";
  ConnectionParameters p;
  if (!DecodeProfile(request, p)) return "ERR FORMAT\n";
  std::string json;
  if (BuildConnectionConfig(p, json) || json.empty()) return "ERR CONFIG\n";
  bool fixture = false;
  for (auto name : {"tls", "reality", "raw", "ws", "xhttp", "include", "exclude", "domains", "large", "huge"}) {
    if (request == EncodeProfile(ProfileFixture(name))) { fixture = true; break; }
  }
  if (!fixture) return "ERR FIXTURE\n";
  const auto result = validate(json);
  return result == 0 ? "OK CORETEST 1\n" : "ERR CORE " + std::to_string(result) + "\n";
}
}  // namespace moonroad
