// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "profile_smoke_policy.h"
#include "profile_fixtures.h"
#include <iostream>

int main() {
  using namespace moonroad;
  unsigned n = 0, failed = 0;
  auto check = [&](bool ok, const char* label) {
    ++n; if (!ok) { ++failed; std::cerr << "FAIL " << label << '\n'; }
  };
  SessionIdentity id{};
  id.sid_size = 12; id.sid[0] = 1; id.sid[1] = 1; id.sid[8] = 5;
  id.logon_low = 7; id.session = 1;
  auto other = id; other.logon_low = 8;
  SessionOwner owner;
  const auto valid = EncodeProfile(ProfileFixture("tls"));
  check(!valid.empty(), "encode");
  check(DispatchProfileSmoke(owner, {}, valid, 0) == "ERR ACCESS\n", "invalid identity");
  check(DispatchProfileSmoke(owner, id, valid, 0) == "ERR OWNER\n", "unclaimed");
  check(DispatchProfileSmoke(owner, id, "CLAIM 1\n", 1) == "OK CLAIM 1\n", "claim");
  for (auto name : {"tls", "reality", "raw", "ws", "xhttp", "include", "exclude", "domains", "large"}) {
    const auto p = ProfileFixture(name);
    const auto wire = EncodeProfile(p);
    ConnectionParameters decoded;
    std::string expected, actual;
    check(!wire.empty() && DecodeProfile(wire, decoded) && EncodeProfile(decoded) == wire, name);
    check(!BuildConnectionConfig(p, expected) && !BuildConnectionConfig(decoded, actual) && !actual.empty() && actual == expected, "JSON parity");
    check(DispatchProfileSmoke(owner, id, wire, 2) == "OK PROFILE 1\n", "dispatch");
  }
  check(EncodeProfile(ProfileFixture("large")).size() > 8192, "large desktop message");
  auto many = ProfileFixture("tls");
  many.split_mode = "include";
  for (unsigned i = 0; i < 666; ++i) {
    many.addresses.push_back("192.0." + std::to_string(i / 256) + "." + std::to_string(i % 256) + "/32");
  }
  const auto large_wire = EncodeProfile(many);
  ConnectionParameters many_decoded;
  std::string many_config;
  ConnectionRoutePlan many_plan;
  check(large_wire.size() > 8192 && DecodeProfile(large_wire, many_decoded) &&
      !BuildConnectionConfig(many_decoded, many_config, &many_plan) &&
      many_plan.selective && many_plan.prefixes == many.addresses, "666 rule route plan and transport");
  check(DispatchProfileSmoke(owner, other, valid, 3) == "ERR OWNER\n", "different logon");
  auto wrong_sid = id; wrong_sid.sid[8] = 6;
  check(DispatchProfileSmoke(owner, wrong_sid, valid, 3) == "ERR OWNER\n", "different SID");
  auto wrong_session = id; wrong_session.session = 2;
  check(DispatchProfileSmoke(owner, wrong_session, valid, 3) == "ERR OWNER\n", "different session");
  auto bad = valid; bad.pop_back();
  check(DispatchProfileSmoke(owner, id, bad, 4) == "ERR FORMAT\n", "truncated");
  bad = valid + "x";
  check(DispatchProfileSmoke(owner, id, bad, 4) == "ERR FORMAT\n", "extra byte");
  bad = valid; bad[8] = '2';
  check(DispatchProfileSmoke(owner, id, bad, 4) == "ERR REQUEST\n", "version");
  bad = valid; bad.replace(kProfileMagic.size() + 4, 4, 4, static_cast<char>(0xff));
  check(DispatchProfileSmoke(owner, id, bad, 4) == "ERR FORMAT\n", "length overflow");
  bad = valid; bad.replace(bad.size()-4, 4, 4, static_cast<char>(0xff));
  check(DispatchProfileSmoke(owner, id, bad, 4) == "ERR FORMAT\n", "count overflow");
  bad = valid; bad.resize(kProfileMaxMessage + 1, 'x');
  check(DispatchProfileSmoke(owner, id, bad, 4) == "ERR FORMAT\n", "size cap");
  ConnectionParameters decoded = ProfileFixture("tls");
  check(!DecodeProfile(bad, decoded) && decoded.address.empty() && decoded.uuid.empty(), "reset on failure");
  auto p = ProfileFixture("tls"); p.port = 0;
  check(DispatchProfileSmoke(owner, id, EncodeProfile(p), 4) == "ERR CONFIG\n", "invalid port");
  p = ProfileFixture("tls"); p.address = "example.com\"}";
  check(DispatchProfileSmoke(owner, id, EncodeProfile(p), 4) == "ERR CONFIG\n", "injection");
  p = ProfileFixture("tls"); p.address = std::string("example\0.com", 12);
  check(DispatchProfileSmoke(owner, id, EncodeProfile(p), 4) == "ERR FORMAT\n", "NUL");
  p = ProfileFixture("tls"); p.transport = "grpc";
  check(DispatchProfileSmoke(owner, id, EncodeProfile(p), 4) == "ERR CONFIG\n", "transport");
  p = ProfileFixture("tls"); p.domains.assign(10001, "example.com");
  check(EncodeProfile(p).empty(), "encode count cap");
  p = ProfileFixture("tls"); p.path.assign(2049, 'x');
  check(EncodeProfile(p).empty(), "encode field cap");
  check(DispatchProfileSmoke(owner, id, "CONNECT 1\n", 4) == "ERR REQUEST\n", "connect disabled");
  check(DispatchProfileSmoke(owner, id, "DISCONNECT 1\n", 4) == "ERR REQUEST\n", "disconnect disabled");
  check(DispatchProfileSmoke(owner, id, valid, 60001) == "ERR OWNER\n", "lease expiry");
  check(DispatchProfileSmoke(owner, id, "CLAIM 1\n", 60002) == "OK CLAIM 1\n", "reclaim");
  check(DispatchProfileSmoke(owner, id, "RELEASE 1\n", 60003) == "OK RELEASE 1\n", "release");
  check(DispatchProfileSmoke(owner, id, valid, 60004) == "ERR OWNER\n", "released");
  // Truncations at every byte boundary cannot be parsed as valid messages.
  bool truncated = true;
  for (std::size_t i = 0; i < valid.size(); ++i) {
    if (DecodeProfile(std::string_view(valid).substr(0,i), decoded)) { truncated = false; break; }
  }
  check(truncated, "all truncations");
  if (failed) return 1;
  std::cout << "PASS profile wire: " << n << " checks\n";
}
