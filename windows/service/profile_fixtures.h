// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "profile_wire.h"
namespace moonroad {
// TEST ONLY. Documentation endpoints and synthetic identifiers.
inline ConnectionParameters ProfileFixture(std::string_view name) {
  ConnectionParameters p;
  p.address = "example.com"; p.uuid = "00000000-0000-4000-8000-000000000001";
  p.port = 443; p.security = "tls";
  if (name == "reality") {
    p.security = "reality"; p.sni = "example.com"; p.fingerprint = "chrome";
    p.public_key = "hSDwCYkwp1R0i33ctD73Wg2_Og0mOBr066SpjqqbTmo";
    p.short_id = "ab12"; p.spider_x = "/"; p.flow = "xtls-rprx-vision";
  }
  if (name == "raw") { p.transport = "raw"; p.address = "2001:db8::1"; p.alpn = {"h2", "http/1.1"}; }
  if (name == "ws") { p.transport = "ws"; p.path = "/ws?ed=2048"; p.host = "example.net"; }
  if (name == "xhttp") { p.transport = "xhttp"; p.path = "/x"; p.xhttp_mode = "stream-up"; }
  if (name == "include") { p.split_mode = "include"; p.addresses = {"192.0.2.0/24", "2001:db8::/32"}; }
  if (name == "exclude") { p.split_mode = "exclude"; p.addresses = {"192.0.2.0/24"}; p.domains = {"example.net"}; }
  if (name == "domains") { p.split_mode = "include"; p.domains = {"example.net"}; }
  if (name == "large" || name == "huge") {
    p.split_mode = "include";
    for (unsigned i = 0; i < (name == "huge" ? 6000U : 1000U); ++i) p.domains.push_back("host" + std::to_string(i) + ".example.net");
  }
  return p;
}
}  // namespace moonroad
