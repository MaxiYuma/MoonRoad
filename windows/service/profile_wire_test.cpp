// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "profile_smoke_policy.h"
#include "profile_fixtures.h"
#include <iostream>
#include <chrono>
#include <sstream>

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
  // Portable policy/serialization stress, not kernel routing or traffic throughput.
  for (const unsigned count : {666U, 1000U, 5000U, 10000U}) {
    auto stress = ProfileFixture("tls"); stress.split_mode = "include";
    for (unsigned i = 0; i < count; ++i) {
      stress.addresses.push_back("198.18." + std::to_string(i / 256) + "." + std::to_string(i % 256) + "/32");
    }
    for (const auto& mode : {std::string("include"), std::string("exclude"), std::string("mixed")}) {
      auto p = stress;
      p.split_mode = mode == "exclude" ? "exclude" : "include";
      if (mode == "mixed") for (unsigned i = 0; i < count; ++i) p.domains.push_back("host" + std::to_string(i) + ".example.net");
      const auto started = std::chrono::steady_clock::now();
      const auto wire = EncodeProfile(p);
      ConnectionParameters d; std::string cfg; ConnectionRoutePlan rp;
      const bool ok = !wire.empty() && DecodeProfile(wire, d) && d.addresses == p.addresses && d.domains == p.domains &&
          !BuildConnectionConfig(d, cfg, &rp) && !cfg.empty() && rp.selective == (mode == "include") &&
          (rp.selective ? rp.prefixes == p.addresses : rp.prefixes == std::vector<std::string>{"0.0.0.0/0", "::/0"});
      check(ok, "large distinct rule lists round trip and route plan");
      const auto us = std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - started).count();
      std::cout << "STRESS " << count << " " << mode << " wire=" << wire.size() << " config=" << cfg.size() << " us=" << us << '\n';
    }
  }
  for (const unsigned count : {666U, 10000U}) {
    auto dual = ProfileFixture("tls"); dual.split_mode = "include";
    for (unsigned i = 0; i < count; ++i) {
      if (i % 2 == 0) {
        dual.addresses.push_back("198.18." + std::to_string(i / 256) + "." + std::to_string(i % 256) + "/32");
      } else {
        std::ostringstream address; address << "2001:db8::" << std::hex << i << "/128";
        dual.addresses.push_back(address.str());
      }
    }
    const auto wire = EncodeProfile(dual);
    ConnectionParameters d; std::string cfg; ConnectionRoutePlan rp;
    check(!wire.empty() && DecodeProfile(wire, d) && d.addresses == dual.addresses &&
        !BuildConnectionConfig(d, cfg, &rp) && rp.selective && rp.prefixes == dual.addresses,
        "large dual stack list round trip");
  }
  auto boundary = ProfileFixture("tls"); boundary.split_mode = "include";
  for (unsigned i = 0; i < 8192; ++i) boundary.domains.push_back(std::to_string(10000 + i) + std::string(57, 'a') + "." + std::string(60, 'b') + ".net");
  std::string boundary_config;
  check(!BuildConnectionConfig(boundary, boundary_config), "native domain budget minus one");
  boundary.domains.front().insert(0, "a");
  check(!BuildConnectionConfig(boundary, boundary_config), "exact native 1 MiB domain budget");
  boundary.domains[1].insert(0, "a");
  check(BuildConnectionConfig(boundary, boundary_config) != nullptr && boundary_config.empty(), "native budget plus one rejected");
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
