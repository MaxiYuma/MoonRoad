// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "config_policy.h"
#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#endif
#include <algorithm>
#include <array>
#include <set>
#include <string_view>

namespace moonroad {
namespace {
using std::string;
using std::string_view;
constexpr size_t kMaxRules = 10000;
constexpr size_t kMaxRuleBytes = 1024 * 1024;
constexpr size_t kMaxConfigBytes = 2 * 1024 * 1024;
bool Digit(char c) { return c >= '0' && c <= '9'; }
bool Alpha(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }
bool Hex(char c) { return Digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'); }
bool Alnum(char c) { return Alpha(c) || Digit(c); }
bool Visible(string_view s, size_t max) {
  return s.size() <= max && std::all_of(s.begin(), s.end(), [](char c) {
    return c >= 0x21 && c <= 0x7e && c != '\\' && c != '"';
  });
}
bool Uuid(string_view s) {
  if (s.size() != 36) return false;
  for (size_t i = 0; i < s.size(); ++i) {
    if (i == 8 || i == 13 || i == 18 || i == 23) { if (s[i] != '-') return false; }
    else if (!Hex(s[i])) return false;
  }
  return true;
}
bool Domain(string_view s, bool suffix) {
  if (s.empty() || s.size() > 253) return false;
  size_t start = 0, labels = 0;
  bool last_alpha = false;
  while (start < s.size()) {
    const auto end = s.find('.', start);
    const auto label = s.substr(start, end == string_view::npos ? end : end - start);
    if (label.empty() || label.size() > 63 || !Alnum(label.front()) || !Alnum(label.back()) ||
        !std::all_of(label.begin(), label.end(), [](char c) { return Alnum(c) || c == '-'; })) return false;
    ++labels;
    last_alpha = std::any_of(label.begin(), label.end(), Alpha);
    if (end == string_view::npos) break;
    start = end + 1;
    if (start == s.size()) return false;
  }
  return last_alpha && (!suffix || labels >= 2);
}
struct Ip { int family = 0; std::array<unsigned char,16> bytes{}; };
bool ParseIp(const string& s, Ip& ip) {
  if (s.empty() || s.size() > 45 || !std::all_of(s.begin(),s.end(),[](char c) {
        return Hex(c) || c == ':' || c == '.';
      })) return false;
  ip.family = s.find(':') == string::npos ? AF_INET : AF_INET6;
#ifdef _WIN32
  return InetPtonA(ip.family, s.c_str(), ip.bytes.data()) == 1;
#else
  return inet_pton(ip.family, s.c_str(), ip.bytes.data()) == 1;
#endif
}
bool Host(const string& s) { Ip ip; return ParseIp(s, ip) || Domain(s, false); }
bool Cidr(const string& s, string& canonical) {
  if (s.size() > 49) return false;
  const auto slash = s.find('/');
  if (slash == string::npos) return false;
  const string addr = s.substr(0, slash), bits = s.substr(slash+1);
  Ip ip;
  if (!ParseIp(addr, ip) || bits.empty() || bits.size() > 3 ||
      !std::all_of(bits.begin(), bits.end(), Digit)) return false;
  unsigned prefix = 0;
  for (char c : bits) prefix = prefix * 10U + static_cast<unsigned>(c - '0');
  const unsigned count = ip.family == AF_INET ? 4U : 16U;
  if (prefix > count * 8U) return false;
  for (unsigned i = 0; i < count; ++i) {
    const unsigned keep = prefix > i * 8U ? std::min(8U, prefix - i * 8U) : 0U;
    const unsigned mask = (0xffU << (8U - keep)) & 0xffU;
    if ((static_cast<unsigned>(ip.bytes[i]) & mask) != ip.bytes[i]) return false;
  }
  char text[46]{};
#ifdef _WIN32
  if (!InetNtopA(ip.family, ip.bytes.data(), text, sizeof(text))) return false;
#else
  if (!inet_ntop(ip.family, ip.bytes.data(), text, sizeof(text))) return false;
#endif
  canonical = string(text) + "/" + std::to_string(prefix);
  for (char& c : canonical) if (c >= 'A' && c <= 'F') c = static_cast<char>(c + ('a' - 'A'));
  return true;
}
bool Key(string_view s) {
  return s.size() == 43 && std::all_of(s.begin(), s.end(), [](char c) {
    return Alnum(c) || c == '-' || c == '_';
  }) && string_view("AEIMQUYcgkosw048").find(s.back()) != string_view::npos;
}
bool Fingerprint(string_view s) {
  return s == "chrome" || s == "firefox" || s == "safari" || s == "ios" ||
         s == "android" || s == "edge" || s == "360" || s == "qq" ||
         s == "random" || s == "randomized";
}
bool Path(string_view s) { return s.empty() || (Visible(s, 2048) && s.front() == '/' && s.substr(0,2) != "//"); }
// All variable strings are validated; still escape JSON delimiters centrally.
string Quote(string_view s) {
  string out = "\"";
  for (char c : s) { if (c == '"' || c == '\\') out += '\\'; out += c; }
  return out + '"';
}
string Array(const std::vector<string>& items, string_view prefix = {}) {
  string out = "[";
  bool first = true;
  for (const auto& item : items) {
    if (!first) out += ',';
    first = false;
    out += Quote(string(prefix) + item);
  }
  return out + ']';
}
}  // namespace

const char* BuildConnectionConfig(const ConnectionParameters& p, string& output, ConnectionRoutePlan* plan) {
  output.clear();
  if (plan) *plan = {};
  if (!Host(p.address) || !Uuid(p.uuid) || p.port == 0 || p.port > 65535) return "ENDPOINT";
  const bool tls = p.security == "tls", reality = p.security == "reality";
  const bool tcp = p.transport == "tcp" || p.transport == "raw";
  const bool ws = p.transport == "ws", xhttp = p.transport == "xhttp";
  if ((!tls && !reality) || (!tcp && !ws && !xhttp)) return "SECURITY_TRANSPORT";
  if (!p.flow.empty() && (p.flow != "xtls-rprx-vision" || !tcp)) return "FLOW";
  if ((!p.sni.empty() && !Host(p.sni)) || (!p.fingerprint.empty() && !Fingerprint(p.fingerprint))) return "TLS_FIELDS";
  if (p.alpn.size() > 8) return "ALPN";
  for (const auto& a : p.alpn) if (a.empty() || !Visible(a, 64) || a.find(',') != string::npos) return "ALPN";
  if (tls && (!p.public_key.empty() || !p.short_id.empty() || !p.spider_x.empty())) return "REALITY_FIELDS";
  if (reality && (p.sni.empty() || !Domain(p.sni, false) || p.fingerprint.empty() || !Key(p.public_key) ||
      p.short_id.size() > 16 || p.short_id.size() % 2 != 0 ||
      !std::all_of(p.short_id.begin(), p.short_id.end(), Hex) || !Path(p.spider_x) || !p.alpn.empty())) return "REALITY_FIELDS";
  if (!Path(p.path) || (!p.host.empty() && !Host(p.host)) ||
      (tcp && (!p.path.empty() || !p.host.empty())) || (!xhttp && !p.xhttp_mode.empty()) ||
      (!p.xhttp_mode.empty() && p.xhttp_mode != "auto" && p.xhttp_mode != "packet-up" &&
       p.xhttp_mode != "stream-up" && p.xhttp_mode != "stream-one")) return "TRANSPORT_FIELDS";
  const bool full = p.split_mode == "full", include = p.split_mode == "include";
  if (!full && !include && p.split_mode != "exclude") return "SPLIT_MODE";
  if (p.addresses.size() > kMaxRules || p.domains.size() > kMaxRules ||
      (full && (!p.addresses.empty() || !p.domains.empty())) ||
      (include && p.addresses.empty() && p.domains.empty())) return "SPLIT_LIMIT";
  // Match the desktop newline-joined input budget (no trailing separator).
  // Count every wire entry, even duplicates, before deduplicating.
  size_t bytes = 0;
  std::vector<string> addresses, domains;
  std::set<string> unique_ip, unique_domain;
  for (const auto& item : p.addresses) {
    string normalized;
    if (!Cidr(item, normalized)) return "CIDR";
    bytes += item.size() + (bytes == 0 ? 0U : 1U);
    if (bytes > kMaxRuleBytes) return "SPLIT_LIMIT";
    if (unique_ip.insert(normalized).second) addresses.push_back(normalized);
  }
  bytes = 0;
  for (auto item : p.domains) {
    if (!Domain(item, true)) return "DOMAIN";
    bytes += item.size() + (bytes == 0 ? 0U : 1U);
    if (bytes > kMaxRuleBytes) return "SPLIT_LIMIT";
    for (char& c : item) if (c >= 'A' && c <= 'Z') c = static_cast<char>(c + ('a' - 'A'));
    if (unique_domain.insert(item).second) domains.push_back(item);
  }
  const bool selective = include && domains.empty() && !addresses.empty() &&
      !unique_ip.count("0.0.0.0/0") && !unique_ip.count("::/0") &&
      !(unique_ip.count("0.0.0.0/1") && unique_ip.count("128.0.0.0/1")) &&
      !(unique_ip.count("::/1") && unique_ip.count("8000::/1"));
  const string routes = selective ? Array(addresses) : "[\"0.0.0.0/0\",\"::/0\"]";
  string stream = "{\"network\":" + Quote(tcp ? "tcp" : p.transport) + ",\"security\":" + Quote(p.security);
  if (tls) {
    stream += ",\"tlsSettings\":{\"serverName\":" + Quote(p.sni.empty() ? p.address : p.sni) + ",\"allowInsecure\":false";
    if (!p.fingerprint.empty()) stream += ",\"fingerprint\":" + Quote(p.fingerprint);
    if (!p.alpn.empty()) stream += ",\"alpn\":" + Array(p.alpn);
    stream += '}';
  } else {
    stream += ",\"realitySettings\":{\"serverName\":" + Quote(p.sni) + ",\"fingerprint\":" + Quote(p.fingerprint) +
      ",\"publicKey\":" + Quote(p.public_key) + ",\"shortId\":" + Quote(p.short_id) + ",\"spiderX\":" + Quote(p.spider_x) + '}';
  }
  if (ws || xhttp) {
    stream += ws ? ",\"wsSettings\":{" : ",\"xhttpSettings\":{";
    stream += "\"path\":" + Quote(p.path.empty() ? "/" : p.path);
    if (!p.host.empty()) stream += ws ? ",\"headers\":{\"Host\":" + Quote(p.host) + '}' : ",\"host\":" + Quote(p.host);
    if (xhttp && !p.xhttp_mode.empty()) stream += ",\"mode\":" + Quote(p.xhttp_mode);
    stream += '}';
  }
  stream += '}';
  string vpn = "{\"tag\":\"vpn\",\"protocol\":\"vless\",\"settings\":{\"vnext\":[{\"address\":" + Quote(p.address) +
      ",\"port\":" + std::to_string(p.port) + ",\"users\":[{\"id\":" + Quote(p.uuid) + ",\"encryption\":\"none\"";
  if (!p.flow.empty()) vpn += ",\"flow\":" + Quote(p.flow);
  vpn += "}]}]},\"streamSettings\":" + stream + '}';
  // Full-capture split modes send conventional DNS/DoT through VPN. The
  // Freedom guard is independent of initial TUN routing (see Xray #7533).
  // Pure selective IP mode keeps its existing system DNS contract.
  const string direct = selective ? "{\"tag\":\"direct\",\"protocol\":\"freedom\"}" :
      "{\"tag\":\"direct\",\"protocol\":\"freedom\",\"settings\":{\"finalRules\":[{\"action\":\"block\",\"network\":\"tcp,udp\",\"port\":\"53,853\"}]}}";
  string config = "{\"log\":{\"loglevel\":\"warning\"},\"inbounds\":[{\"port\":0,\"tag\":\"moonroad-tun\",\"protocol\":\"tun\"";
  if (!full && !domains.empty()) config += ",\"sniffing\":{\"enabled\":true,\"destOverride\":[\"http\",\"tls\",\"quic\"],\"routeOnly\":true}";
  config += ",\"settings\":{\"name\":\"MoonRoad-TUN\",\"mtu\":1500,\"gateway\":[\"10.254.253.1/30\",\"fd42:6e6f:7661::1/64\"]";
  if (!selective) config += ",\"dns\":[\"1.1.1.1\",\"9.9.9.9\"],\"autoSystemWfpBlockLeak\":[\"dns\",\"misconfigtun\"]";
  config += ",\"autoSystemRoutingTable\":" + routes + ",\"autoOutboundsInterface\":\"auto\"}}],\"outbounds\":[";
  config += full ? vpn : selective ? direct + ',' + vpn : vpn + ',' + direct;
  config += ']';
  if (!full) {
    const string match = include ? "vpn" : "direct", fallback = include ? "direct" : "vpn";
    const string rule = "{\"type\":\"field\",\"inboundTag\":[\"moonroad-tun\"],";
    config += ",\"routing\":{\"domainStrategy\":\"AsIs\",\"rules\":[";
    if (!selective) config += rule + "\"network\":\"tcp,udp\",\"port\":\"53,853\",\"outboundTag\":\"vpn\"},";
    if (!domains.empty()) config += rule + "\"domain\":" + Array(domains, "domain:") + ",\"outboundTag\":" + Quote(match) + "},";
    if (!addresses.empty()) config += rule + "\"ip\":" + Array(addresses) + ",\"outboundTag\":" + Quote(match) + "},";
    config += rule + "\"network\":\"tcp,udp\",\"outboundTag\":" + Quote(fallback) + "}]}";
  }
  config += '}';
  if (config.size() > kMaxConfigBytes) return "CONFIG_LIMIT";
  if (plan) {
    plan->selective = selective;
    plan->prefixes = selective ? addresses : std::vector<string>{"0.0.0.0/0", "::/0"};
  }
  output.swap(config);
  return nullptr;
}
}  // namespace moonroad
