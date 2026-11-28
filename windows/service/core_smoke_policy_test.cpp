// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "core_smoke_policy.h"
#include <iostream>

int main() {
  using namespace novalink;
  unsigned calls = 0, checks = 0, failures = 0;
  auto check = [&](bool ok, const char* label) {
    ++checks; if (!ok) { ++failures; std::cerr << "FAIL " << label << '\n'; }
  };
  SessionIdentity id{};
  id.sid_size = 12; id.sid[0] = 1; id.sid[1] = 1; id.sid[8] = 5;
  id.logon_low = 7; id.session = 1;
  auto other = id; other.logon_low = 8;
  SessionOwner owner;
  unsigned result = 0;
  std::string received;
  auto validate = [&](std::string_view json) { ++calls; received.assign(json); return result; };
  auto call = [&](const SessionIdentity& caller, std::string_view request, std::uint64_t time) {
    return DispatchCoreSmoke(owner, caller, request, time, validate);
  };
  const auto valid = EncodeProfile(ProfileFixture("tls"));
  check(call({}, valid, 0) == "ERR ACCESS\n", "identity");
  check(call(id, valid, 0) == "ERR OWNER\n", "unclaimed");
  check(call(id, "CLAIM 1\n", 1) == "OK CLAIM 1\n", "claim");
  check(call(other, valid, 2) == "ERR OWNER\n", "other logon");
  check(call(id, valid.substr(0, valid.size()-1), 3) == "ERR FORMAT\n", "truncated");
  auto p = ProfileFixture("tls"); p.port = 0;
  check(call(id, EncodeProfile(p), 3) == "ERR CONFIG\n", "invalid");
  p = ProfileFixture("tls"); p.address = "example.org";
  check(call(id, EncodeProfile(p), 3) == "ERR FIXTURE\n", "nonfixture");
  check(call(id, "CONNECT 1\n", 3) == "ERR REQUEST\n", "connect disabled");
  check(call(id, "DISCONNECT 1\n", 3) == "ERR REQUEST\n", "disconnect disabled");
  check(calls == 0, "no unauthorized callback");
  for (auto name : {"tls", "reality", "raw", "ws", "xhttp", "include", "exclude", "domains", "large", "huge"}) {
    auto fixture = ProfileFixture(name);
    std::string expected;
    check(!BuildConnectionConfig(fixture, expected), "fixture config");
    check(call(id, EncodeProfile(fixture), 4) == "OK CORETEST 1\n", name);
    check(received == expected, "exact generated JSON");
  }
  check(received.size() > 65536, "large stdin payload");
  check(calls == 10, "one callback per fixture");
  result = 1460;
  check(call(id, valid, 5) == "ERR CORE 1460\n", "core timeout propagated");
  check(calls == 11, "failed callback counted");
  check(call(id, valid, 60001) == "ERR OWNER\n", "expired");
  check(calls == 11, "no expired callback");
  if (failures) return 1;
  std::cout << "PASS core smoke policy: " << checks << " checks\n";
}
