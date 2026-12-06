// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "config_policy.h"
#include <iostream>
#include <string_view>

namespace {
using moonroad::ConnectionParameters;
using moonroad::BuildConnectionConfig;
ConnectionParameters Base() {
  ConnectionParameters p;
  p.address = "example.com";
  p.uuid = "00000000-0000-4000-8000-000000000001";
  p.port = 443;
  p.security = "tls";
  return p;
}
ConnectionParameters Reality() {
  auto p = Base();
  p.security = "reality"; p.sni = "example.com"; p.fingerprint = "chrome";
  // RFC 7748 example public value, not a live profile.
  p.public_key = "hSDwCYkwp1R0i33ctD73Wg2_Og0mOBr066SpjqqbTmo";
  p.short_id = "ab12"; p.spider_x = "/"; p.flow = "xtls-rprx-vision";
  return p;
}
int checks = 0;
int failures = 0;
void Check(bool ok, const char* label) {
  ++checks;
  if (!ok) { ++failures; std::cerr << "FAIL " << label << '\n'; }
}
bool Has(const std::string& s, std::string_view pattern) { return s.find(pattern) != std::string::npos; }
std::string Accept(const ConnectionParameters& p, const char* label) {
  std::string out;
  Check(BuildConnectionConfig(p, out) == nullptr && !out.empty(), label);
  return out;
}
void Reject(const ConnectionParameters& p, const char* label) {
  std::string out = "old configuration";
  Check(BuildConnectionConfig(p, out) != nullptr && out.empty(), label);
}
ConnectionParameters Fixture(std::string_view name) {
  auto p = name == "reality" ? Reality() : Base();
  if (name == "include") { p.split_mode = "include"; p.addresses = {"192.0.2.0/24", "2001:db8::/32"}; }
  if (name == "domains") { p.split_mode = "include"; p.domains = {"example.net"}; }
  if (name == "mixed") { p.split_mode = "include"; p.domains = {"example.net"}; p.addresses = {"1.1.1.1/32", "2001:db8::/32"}; }
  if (name == "wide") { p.split_mode = "include"; p.addresses = {"0.0.0.0/0"}; }
  if (name == "exclude-ip") { p.split_mode = "exclude"; p.addresses = {"1.1.1.1/32", "9.9.9.9/32"}; }
  if (name == "exclude-domains") { p.split_mode = "exclude"; p.domains = {"example.net"}; }
  if (name == "exclude-empty") { p.split_mode = "exclude"; }
  if (name == "exclude") { p.split_mode = "exclude"; p.addresses = {"192.0.2.0/24"}; p.domains = {"example.net"}; }
  if (name == "ws") { p.transport = "ws"; p.host = "example.net"; p.path = "/ws?ed=2048"; }
  if (name == "xhttp") { p.transport = "xhttp"; p.path = "/x"; p.xhttp_mode = "stream-up"; }
  return p;
}
int Tests() {
  auto p = Base();
  auto out = Accept(p, "TLS full");
  Check(Has(out, "\"allowInsecure\":false") && !Has(out, "\"freedom\"") && !Has(out, "\"routing\":"), "TLS fixed policy");
  Check(Has(out, "\"autoSystemRoutingTable\":[\"0.0.0.0/0\",\"::/0\"]") && Has(out, "autoSystemWfpBlockLeak"), "full routes and leak settings");
  out = Accept(Reality(), "REALITY TCP vision");
  Check(Has(out, "\"realitySettings\"") && Has(out, "xtls-rprx-vision") && !Has(out, "tlsSettings"), "REALITY mapping");
  out = Accept(Fixture("ws"), "WS");
  Check(Has(out, "\"headers\":{\"Host\":\"example.net\"}") && Has(out, "/ws?ed=2048"), "WS fields");
  out = Accept(Fixture("xhttp"), "XHTTP");
  Check(Has(out, "\"mode\":\"stream-up\""), "XHTTP mode");
  p = Base(); p.transport = "raw"; p.alpn = {"h2", "http/1.1"}; p.address = "2001:db8::1";
  out = Accept(p, "raw IPv6 ALPN");
  Check(Has(out, "\"network\":\"tcp\"") && Has(out, "\"alpn\":[\"h2\",\"http/1.1\"]"), "raw normalization");
  out = Accept(Fixture("include"), "IP include");
  Check(Has(out, "\"autoSystemRoutingTable\":[\"192.0.2.0/24\",\"2001:db8::/32\"]") && !Has(out, "autoSystemWfpBlockLeak") && !Has(out, "\"dns\":") && Has(out, "\"outbounds\":[{\"tag\":\"direct\""), "selective routing");
  out = Accept(Fixture("domains"), "domain include");
  Check(Has(out, "domain:example.net") && Has(out, "\"routeOnly\":true") && Has(out, "autoSystemWfpBlockLeak"), "domain routing");
  out = Accept(Fixture("exclude"), "exclude");
  Check(Has(out, "\"outbounds\":[{\"tag\":\"vpn\"") && Has(out, "\"domain\":[\"domain:example.net\"],\"outboundTag\":\"direct\""), "exclude priority");
  p = Fixture("include"); p.addresses = {"0.0.0.0/1", "128.0.0.0/1"};
  out = Accept(p, "split default pair"); Check(Has(out, "autoSystemWfpBlockLeak"), "default pair retains full policy");
  p.addresses = {"0:0:0:0:0:0:0:0/000"}; out = Accept(p, "IPv6 default alias"); Check(Has(out, "autoSystemWfpBlockLeak"), "IPv6 default normalized");
  p = Fixture("include"); p.addresses = {"2001:DB8::/32", "2001:db8:0::/32"};
  out = Accept(p, "IP dedup"); Check(Has(out, "\"autoSystemRoutingTable\":[\"2001:db8::/32\"]"), "canonical dedup");
  p = Base(); p.address = "https://example.com"; Reject(p, "URL address");
  p = Base(); p.address = "example.com\"}"; Reject(p, "JSON injection");
  p = Base(); p.address = std::string("example.com\0evil", 16); Reject(p, "embedded NUL");
  p = Base(); p.address = "999.1.2.3"; Reject(p, "invalid IP");
  p = Base(); p.address = "fe80::1%3"; Reject(p, "scoped IP");
  p = Base(); p.port = 0; Reject(p, "zero port");
  p = Base(); p.port = 65536; Reject(p, "oversize port");
  p = Base(); p.uuid = "secret"; Reject(p, "invalid UUID");
  p = Base(); p.security = "none"; Reject(p, "plaintext");
  p = Base(); p.transport = "grpc"; Reject(p, "unsupported transport");
  p = Base(); p.fingerprint = "unknown"; Reject(p, "unknown fingerprint");
  p = Base(); p.alpn = {"h2\n"}; Reject(p, "ALPN control character");
  p = Base(); p.alpn.assign(9, "h2"); Reject(p, "ALPN count");
  p = Base(); p.public_key = Reality().public_key; Reject(p, "mixed security fields");
  p = Reality(); p.public_key = "test"; Reject(p, "short public key");
  p = Reality(); p.public_key.back() = 'B'; Reject(p, "noncanonical base64 key");
  p = Reality(); p.short_id = "abc"; Reject(p, "odd short id");
  p = Reality(); p.short_id = "gg"; Reject(p, "nonhex short id");
  p = Reality(); p.sni.clear(); Reject(p, "missing SNI");
  p = Reality(); p.fingerprint.clear(); Reject(p, "missing fingerprint");
  p = Reality(); p.transport = "ws"; Reject(p, "invalid flow transport");
  p = Fixture("ws"); p.path = "https://example.net"; Reject(p, "absolute WS URL");
  p = Fixture("ws"); p.path = "/a\r\nX: y"; Reject(p, "path control characters");
  p = Fixture("ws"); p.host = "example.net\r\n"; Reject(p, "header injection");
  p = Fixture("xhttp"); p.xhttp_mode = "arbitrary"; Reject(p, "invalid XHTTP mode");
  p = Base(); p.path = "/unexpected"; Reject(p, "irrelevant path");
  p = Base(); p.split_mode = "unknown"; Reject(p, "invalid split mode");
  p = Base(); p.split_mode = "include"; Reject(p, "empty include");
  p = Base(); p.addresses = {"192.0.2.0/24"}; Reject(p, "full with rules");
  p = Fixture("include"); p.addresses = {"192.0.2.1/24"}; Reject(p, "CIDR host bits");
  p.addresses = {"192.0.2.0/33"}; Reject(p, "CIDR prefix");
  p.addresses = {"geoip:private"}; Reject(p, "Xray IP directive");
  p.addresses = {"2001:db8::/129"}; Reject(p, "IPv6 prefix");
  p = Fixture("domains"); p.domains = {"regexp:.*"}; Reject(p, "Xray domain directive");
  p.domains = {"*.example.net"}; Reject(p, "unnormalized wildcard");
  p.domains = {"192.0.2.1"}; Reject(p, "IP as domain");
  p.domains.assign(10001, "example.net"); Reject(p, "rule count bound");
  p.domains.assign(10000, std::string(63,'a') + '.' + std::string(63,'b') + ".net"); Reject(p, "rule byte bound");
  moonroad::ConnectionRoutePlan plan;
  Check(!BuildConnectionConfig(Base(), out, &plan) && !plan.selective &&
      plan.prefixes == std::vector<std::string>{"0.0.0.0/0", "::/0"}, "full route plan");
  Check(!BuildConnectionConfig(Fixture("include"), out, &plan) && plan.selective &&
      plan.prefixes == std::vector<std::string>{"192.0.2.0/24", "2001:db8::/32"}, "selective route plan");
  Check(!BuildConnectionConfig(Fixture("domains"), out, &plan) && !plan.selective &&
      plan.prefixes.size() == 2, "domain plan retains full capture");
  Check(!BuildConnectionConfig(Fixture("exclude"), out, &plan) && !plan.selective &&
      plan.prefixes.size() == 2, "exclude plan retains full capture");
  p = Fixture("include"); p.addresses = {"0.0.0.0/1", "128.0.0.0/1"};
  Check(!BuildConnectionConfig(p, out, &plan) && !plan.selective &&
      plan.prefixes.size() == 2, "paired half-default plan");
  // Split routing: test the native generator used by the installed service.
  for (const auto& prefix : {"192.0.2.0/24", "2001:db8::/32", "192.0.2.9/32", "2001:db8::9/128"}) {
    auto selective = Base(); selective.split_mode = "include"; selective.addresses = {prefix};
    Check(!BuildConnectionConfig(selective, out, &plan) && plan.selective &&
        plan.prefixes == selective.addresses, "single-family and host route plan");
    Check(Has(out, std::string("\"ip\":[\"") + prefix + "\"],\"outboundTag\":\"vpn\"") &&
        Has(out, "\"network\":\"tcp,udp\",\"outboundTag\":\"direct\"") &&
        !Has(out, "\"dns\":") && !Has(out, "\"sniffing\":"), "selective IP routing and fallback");
  }
  auto mixed = Fixture("include"); mixed.domains = {"EXAMPLE.net", "example.net"};
  Check(!BuildConnectionConfig(mixed, out, &plan) && !plan.selective &&
      plan.prefixes == std::vector<std::string>{"0.0.0.0/0", "::/0"}, "mixed rules capture full table");
  for (const auto* mode : {"include", "exclude"}) {
    mixed.split_mode = mode;
    Check(!BuildConnectionConfig(mixed, out, &plan), "mixed rules config");
    const std::string match = mixed.split_mode == "include" ? "vpn" : "direct";
    const std::string fallback = mixed.split_mode == "include" ? "direct" : "vpn";
    const auto domain_pos = out.find("\"domain\":[\"domain:example.net\"],\"outboundTag\":\"" + match + "\"");
    const auto ip_pos = out.find("\"ip\":[\"192.0.2.0/24\",\"2001:db8::/32\"],\"outboundTag\":\"" + match + "\"");
    const auto fallback_pos = out.find("\"network\":\"tcp,udp\",\"outboundTag\":\"" + fallback + "\"");
    Check(domain_pos != std::string::npos && ip_pos != std::string::npos && fallback_pos != std::string::npos &&
        domain_pos < ip_pos && ip_pos < fallback_pos && Has(out, "\"domainStrategy\":\"AsIs\"") &&
        Has(out, "\"routeOnly\":true"), "domain OR IP order and fallback");
  }
  // DNS priority and independent Freedom guard must survive every full-capture
  // split variant, including rules which match the DNS server IP itself.
  const std::string dns_rule = "\"network\":\"tcp,udp\",\"port\":\"53,853\",\"outboundTag\":\"vpn\"";
  const std::string guard = "\"finalRules\":[{\"action\":\"block\",\"network\":\"tcp,udp\",\"port\":\"53,853\"}]";
  for (const auto* name : {"domains", "mixed", "wide", "exclude", "exclude-ip", "exclude-domains", "exclude-empty"}) {
    out = Accept(Fixture(name), name);
    const auto first_rule = out.find("\"rules\":[");
    const auto dns_pos = out.find(dns_rule);
    Check(first_rule != std::string::npos && dns_pos != std::string::npos &&
        dns_pos == first_rule + std::string("\"rules\":[{\"type\":\"field\",\"inboundTag\":[\"moonroad-tun\"],").size() &&
        Has(out, guard) && Has(out, "\"outbounds\":[{\"tag\":\"vpn\""), "DNS first, protected direct, VPN default");
  }
  out = Accept(Fixture("include"), "DNS selective unchanged");
  Check(!Has(out, dns_rule) && !Has(out, guard), "selective IP keeps system DNS");
  out = Accept(Base(), "DNS full unchanged");
  Check(!Has(out, guard) && !Has(out, "\"routing\":"), "full mode has only VPN");
  auto empty_exclude = Base(); empty_exclude.split_mode = "exclude";
  Check(!BuildConnectionConfig(empty_exclude, out, &plan) && !plan.selective &&
      Has(out, "\"network\":\"tcp,udp\",\"outboundTag\":\"vpn\""), "empty exclude routes VPN");
  p.port = 0;
  Check(BuildConnectionConfig(p, out, &plan) && out.empty() &&
      !plan.selective && plan.prefixes.empty(), "invalid clears plan");
  if (failures) return 1;
  std::cout << "PASS " << checks << " configuration policy checks\n";
  return 0;
}
}  // namespace
int main(int argc, char** argv) {
  if (argc == 1) return Tests();
  if (argc == 3 && std::string_view(argv[1]) == "--fixture") {
    const std::string_view name = argv[2];
    if (name != "tls" && name != "reality" && name != "ws" && name != "xhttp" &&
        name != "include" && name != "domains" && name != "exclude" &&
        name != "mixed" && name != "wide" && name != "exclude-ip" &&
        name != "exclude-domains" && name != "exclude-empty") return 2;
    std::string out;
    if (BuildConnectionConfig(Fixture(name), out)) return 1;
    std::cout << out << '\n'; // fixed synthetic inputs only; never user profiles
    return 0;
  }
  return 2;
}
