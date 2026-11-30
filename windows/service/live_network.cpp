// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <cfgmgr32.h>
#include <objbase.h>
#include <algorithm>
#include <cstring>
#include <utility>
#include <set>
#include "live_network.h"

namespace moonroad {
namespace {
constexpr wchar_t kAlias[] = L"MoonRoad-TUN";
struct Snapshot {
  bool present = false, up = false, collision = false;
  ULONG oper = 0, routes = 0, addresses = 0, dns = 0, legacy_dns = 0;
  bool ip4 = false, ip6 = false, d1 = false, d2 = false;
  bool r4 = false, r6 = false, low4 = false, high4 = false, low6 = false, high6 = false;
  LiveNetwork::Dns other_dns, other_routes, other_addresses;
  std::set<std::string> own_prefixes;
};
// Compare network bits of literal addresses, including partial bytes.
bool Prefix(const SOCKADDR_INET& a, ADDRESS_FAMILY family, const char* text, unsigned bits) {
  if (a.si_family != family || bits > (family == AF_INET ? 32U : 128U)) return false;
  unsigned char expected[16]{};
  if (InetPtonA(family, text, expected) != 1) return false;
  const auto* actual = family == AF_INET ? reinterpret_cast<const unsigned char*>(&a.Ipv4.sin_addr)
      : reinterpret_cast<const unsigned char*>(&a.Ipv6.sin6_addr);
  for (unsigned i = 0; i < bits; ++i) {
    const unsigned mask = 0x80U >> (i % 8);
    if ((actual[i/8] & mask) != (expected[i/8] & mask)) return false;
  }
  return true;
}
std::string Key(const SOCKADDR_INET& a) {
  std::string key;
  if (a.si_family == AF_INET) {
    key = "4"; key.append(reinterpret_cast<const char*>(&a.Ipv4.sin_addr), sizeof(IN_ADDR));
  } else if (a.si_family == AF_INET6) {
    key = "6"; key.append(reinterpret_cast<const char*>(&a.Ipv6.sin6_addr), sizeof(IN6_ADDR));
    key.append(reinterpret_cast<const char*>(&a.Ipv6.sin6_scope_id), sizeof(ULONG));
  }
  return key;
}
void Sort(LiveNetwork::Dns& map) {
  for (auto& item : map) std::sort(item.second.begin(), item.second.end());
}
bool Overlap(const SOCKADDR_INET& a, unsigned bits) {
  // Default routes are expected on the physical network. Reject other routes
  // or addresses overlapping either fixed TUN subnet.
  if (bits == 0) return false;
  return Prefix(a, AF_INET, "10.254.253.0", std::min(bits, 30U)) ||
      Prefix(a, AF_INET6, "fd42:6e6f:7661::", std::min(bits, 64U));
}
CONFIGRET Pnp(const GUID& guid) {
  if (IsEqualGUID(guid, GUID{})) return CR_INVALID_DATA;
  wchar_t value[39]{};
  if (StringFromGUID2(guid, value, 39) != 39) return CR_INVALID_DATA;
  std::wstring id = L"SWD\\WINTUN\\"; id += value;
  DEVINST node = 0;
  return CM_Locate_DevNodeW(&node, id.data(), CM_LOCATE_DEVNODE_NORMAL);
}
DWORD DnsSnapshot(Snapshot& s, ULONGLONG luid) {
  ULONG size = 15 * 1024;
  std::vector<unsigned char> buffer;
  DWORD error = ERROR_BUFFER_OVERFLOW;
  for (int i = 0; i < 3; ++i) {
    if (!size || size > 1024 * 1024) return ERROR_INVALID_DATA;
    buffer.resize(size);
    error = GetAdaptersAddresses(AF_UNSPEC, GAA_FLAG_INCLUDE_ALL_INTERFACES |
        GAA_FLAG_SKIP_UNICAST | GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
        GAA_FLAG_SKIP_FRIENDLY_NAME, nullptr, reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buffer.data()), &size);
    if (error != ERROR_BUFFER_OVERFLOW) break;
  }
  if (error) return error;
  for (auto* a = reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buffer.data()); a; a = a->Next) {
    for (auto* d = a->FirstDnsServerAddress; d; d = d->Next) {
      const auto* sa = d->Address.lpSockaddr;
      const int n = d->Address.iSockaddrLength;
      if (!sa || n < static_cast<int>(sizeof(sa->sa_family))) return ERROR_INVALID_DATA;
      SOCKADDR_INET ip{};
      std::string key;
      if (sa->sa_family == AF_INET && n >= static_cast<int>(sizeof(SOCKADDR_IN))) {
        std::memcpy(&ip.Ipv4, sa, sizeof(SOCKADDR_IN));
        key = "4"; key.append(reinterpret_cast<const char*>(&ip.Ipv4.sin_addr), sizeof(IN_ADDR));
      } else if (sa->sa_family == AF_INET6 && n >= static_cast<int>(sizeof(SOCKADDR_IN6))) {
        std::memcpy(&ip.Ipv6, sa, sizeof(SOCKADDR_IN6));
        key = "6"; key.append(reinterpret_cast<const char*>(&ip.Ipv6.sin6_addr), sizeof(IN6_ADDR));
        key.append(reinterpret_cast<const char*>(&ip.Ipv6.sin6_scope_id), sizeof(ULONG));
      } else return ERROR_INVALID_DATA;
      if (luid && a->Luid.Value == luid) {
        ++s.dns;
        // Windows may report these legacy site-local DNS defaults when
        // the selective TUN has no configured DNS. Count them separately;
        // never remove them from the raw cleanup or full-tunnel checks.
        if (Prefix(ip, AF_INET6, "fec0:0:0:ffff::1", 128) ||
            Prefix(ip, AF_INET6, "fec0:0:0:ffff::2", 128) ||
            Prefix(ip, AF_INET6, "fec0:0:0:ffff::3", 128)) ++s.legacy_dns;
        s.d1 |= Prefix(ip, AF_INET, "1.1.1.1", 32);
        s.d2 |= Prefix(ip, AF_INET, "9.9.9.9", 32);
      } else s.other_dns[a->Luid.Value].push_back(std::move(key));
    }
  }
  Sort(s.other_dns);
  return ERROR_SUCCESS;
}
DWORD Read(LiveNetwork& target, Snapshot& s, bool discover) {
  PMIB_IF_TABLE2 ifs = nullptr;
  DWORD error = GetIfTable2(&ifs);
  if (error) return error;
  for (ULONG i = 0; i < ifs->NumEntries; ++i) {
    const auto& row = ifs->Table[i];
    const bool alias = CompareStringOrdinal(row.Alias, -1, kAlias, -1, TRUE) == CSTR_EQUAL;
    const bool tracked = target.luid && (row.InterfaceLuid.Value == target.luid || IsEqualGUID(row.InterfaceGuid, target.guid));
    if (!alias && !tracked) {
      // Reject residual adapters of both brands until migration has completed.
      if (CompareStringOrdinal(row.Alias, 8, L"MoonRoad", 8, TRUE) == CSTR_EQUAL ||
          CompareStringOrdinal(row.Alias, 8, L"NovaLink", 8, TRUE) == CSTR_EQUAL) s.collision = true;
      continue;
    }
    if (s.present || !alias || (target.luid && (row.InterfaceLuid.Value != target.luid || !IsEqualGUID(row.InterfaceGuid, target.guid)))) {
      FreeMibTable(ifs); return ERROR_DUP_NAME;
    }
    s.present = true; s.up = row.OperStatus == IfOperStatusUp; s.oper = static_cast<ULONG>(row.OperStatus);
    if (discover && !target.luid) { target.luid = row.InterfaceLuid.Value; target.guid = row.InterfaceGuid; }
  }
  FreeMibTable(ifs);
  PMIB_UNICASTIPADDRESS_TABLE ips = nullptr;
  error = GetUnicastIpAddressTable(AF_UNSPEC, &ips);
  if (error) return error;
  for (ULONG i = 0; i < ips->NumEntries; ++i) {
    const auto& row = ips->Table[i];
    if (target.luid && row.InterfaceLuid.Value == target.luid) {
      ++s.addresses;
      if (row.DadState == IpDadStatePreferred) {
        s.ip4 |= row.OnLinkPrefixLength == 30 && Prefix(row.Address, AF_INET, "10.254.253.1", 32);
        s.ip6 |= row.OnLinkPrefixLength == 64 && Prefix(row.Address, AF_INET6, "fd42:6e6f:7661::1", 128);
      }
    } else {
      if (Overlap(row.Address, row.Address.si_family == AF_INET ? 32U : 128U)) s.collision = true;
      std::string key = Key(row.Address);
      if (key.empty()) { FreeMibTable(ips); return ERROR_INVALID_DATA; }
      key.push_back(static_cast<char>(row.OnLinkPrefixLength));
      s.other_addresses[row.InterfaceLuid.Value].push_back(std::move(key));
    }
  }
  FreeMibTable(ips);
  PMIB_IPFORWARD_TABLE2 rt = nullptr;
  error = GetIpForwardTable2(AF_UNSPEC, &rt);
  if (error) return error;
  for (ULONG i = 0; i < rt->NumEntries; ++i) {
    const auto& row = rt->Table[i]; const auto& p = row.DestinationPrefix;
    if (target.luid && row.InterfaceLuid.Value == target.luid) {
      ++s.routes;
      // Canonical binary prefix, independent of Windows textual formatting.
      SOCKADDR_INET address = p.Prefix;
      if (address.si_family == AF_INET6) address.Ipv6.sin6_scope_id = 0;
      auto key = Key(address);
      if (key.empty()) { FreeMibTable(rt); return ERROR_INVALID_DATA; }
      key.push_back(static_cast<char>(p.PrefixLength));
      s.own_prefixes.insert(std::move(key));
      s.r4 |= p.PrefixLength == 0 && p.Prefix.si_family == AF_INET;
      s.r6 |= p.PrefixLength == 0 && p.Prefix.si_family == AF_INET6;
      s.low4 |= p.PrefixLength == 1 && Prefix(p.Prefix, AF_INET, "0.0.0.0", 1);
      s.high4 |= p.PrefixLength == 1 && Prefix(p.Prefix, AF_INET, "128.0.0.0", 1);
      s.low6 |= p.PrefixLength == 1 && Prefix(p.Prefix, AF_INET6, "::", 1);
      s.high6 |= p.PrefixLength == 1 && Prefix(p.Prefix, AF_INET6, "8000::", 1);
    } else {
      if (Overlap(p.Prefix, p.PrefixLength)) s.collision = true;
      std::string key = Key(p.Prefix), next = Key(row.NextHop);
      if (key.empty() || next.empty()) { FreeMibTable(rt); return ERROR_INVALID_DATA; }
      key.push_back(static_cast<char>(p.PrefixLength)); key += next;
      key.append(reinterpret_cast<const char*>(&row.Metric), sizeof(row.Metric));
      s.other_routes[row.InterfaceLuid.Value].push_back(std::move(key));
    }
  }
  FreeMibTable(rt);
  Sort(s.other_routes); Sort(s.other_addresses);
  return DnsSnapshot(s, target.luid);
}
}
DWORD LiveNetwork::Preflight() {
  *this = {};
  Snapshot s;
  const DWORD error = Read(*this, s, false);
  if (error) return error;
  if (s.present || s.collision) return ERROR_ALREADY_EXISTS;
  baseline = std::move(s.other_dns);
  baseline_routes = std::move(s.other_routes); baseline_addresses = std::move(s.other_addresses);
  baseline_set = true;
  return ERROR_SUCCESS;
}
namespace {
std::string ExpectedPrefix(const std::string& text) {
  const auto slash = text.find('/');
  if (slash == std::string::npos) return {};
  const auto ip = text.substr(0, slash);
  SOCKADDR_INET addr{};
  addr.si_family = ip.find(':') == std::string::npos ? AF_INET : AF_INET6;
  void* dest = addr.si_family == AF_INET ? static_cast<void*>(&addr.Ipv4.sin_addr)
      : static_cast<void*>(&addr.Ipv6.sin6_addr);
  if (InetPtonA(addr.si_family, ip.c_str(), dest) != 1) return {};
  unsigned length = 0;
  if (slash + 1 == text.size()) return {};
  for (size_t i = slash + 1; i < text.size(); ++i) {
    if (text[i] < '0' || text[i] > '9') return {};
    length = length * 10U + static_cast<unsigned>(text[i] - '0');
    if (length > (addr.si_family == AF_INET ? 32U : 128U)) return {};
  }
  auto key = Key(addr);
  key.push_back(static_cast<char>(length));
  return key;
}
bool RoutesReady(const Snapshot& s, const ConnectionRoutePlan& plan) {
  if (!plan.selective) return (s.r4 || (s.low4 && s.high4)) && (s.r6 || (s.low6 && s.high6));
  // Selective IP mode must not acquire a full default route or full pair.
  if (plan.prefixes.empty() || s.r4 || s.r6 || (s.low4 && s.high4) || (s.low6 && s.high6)) return false;
  for (const auto& prefix : plan.prefixes) {
    const auto key = ExpectedPrefix(prefix);
    if (key.empty() || !s.own_prefixes.count(key)) return false;
  }
  // Single half-default routes are permitted only if explicitly requested.
  for (const auto* wide : {"0.0.0.0/1", "128.0.0.0/1", "::/1", "8000::/1"}) {
    if (s.own_prefixes.count(ExpectedPrefix(wide)) &&
        std::find(plan.prefixes.begin(), plan.prefixes.end(), wide) == plan.prefixes.end()) return false;
  }
  return true;
}
}
DWORD LiveNetwork::Observe(bool active, bool* baseline_changed) {
  if (baseline_changed) *baseline_changed = false;
  if (!baseline_set) return ERROR_INVALID_DATA;
  Snapshot s;
  const DWORD error = Read(*this, s, true);
  if (error) return error;
  if (active) {
    if (s.present && Pnp(guid) == CR_SUCCESS) identity_verified = true;
    // No configured DNS is expected for selective IP capture. The only
    // exception is the bounded set of Windows legacy IPv6 defaults above.
    // Reject every other DNS address, and retain the exact route checks.
    const bool dns_ready = plan.selective ? s.dns == s.legacy_dns : s.dns == 2 && s.d1 && s.d2;
    return s.present && s.up && s.ip4 && s.ip6 && RoutesReady(s, plan) && dns_ready &&
        !s.collision && identity_verified && Pnp(guid) == CR_SUCCESS ? ERROR_SUCCESS : ERROR_NOT_READY;
  }
  const bool offline = !s.present || (identity_verified && luid && (s.oper == IfOperStatusDown || s.oper == IfOperStatusNotPresent));
  const bool own_clean = offline && (!luid || Pnp(guid) == CR_NO_SUCH_DEVNODE) &&
      !s.routes && !s.addresses && !s.dns && !s.collision;
  if (!own_clean) return ERROR_BUSY;
  const bool baseline_matches = s.other_dns == baseline && s.other_routes == baseline_routes &&
      s.other_addresses == baseline_addresses;
#ifdef MOONROAD_SERVICE_CANDIDATE
  // Only a completed observation with own_clean can report drift.
  // Do not mistake an ERROR_RETRY returned by a Windows API for clean.
  if (baseline_changed) {
    *baseline_changed = !baseline_matches;
    return ERROR_SUCCESS;
  }
  return baseline_matches ? ERROR_SUCCESS : ERROR_RETRY;
#else
  return baseline_matches ? ERROR_SUCCESS : ERROR_BUSY;
#endif
}
// Read only the adapter verified during this session, not an alias match alone.
DWORD LiveNetwork::Traffic(ULONGLONG& rx, ULONGLONG& tx) const {
  if (!identity_verified || !luid) return ERROR_NOT_READY;
  MIB_IF_ROW2 row{};
  row.InterfaceLuid.Value = luid;
  const DWORD error = GetIfEntry2(&row);
  if (error) return error;
  if (!IsEqualGUID(row.InterfaceGuid, guid) || row.OperStatus != IfOperStatusUp ||
      CompareStringOrdinal(row.Alias, -1, kAlias, -1, TRUE) != CSTR_EQUAL) return ERROR_NOT_READY;
  rx = row.InOctets;
  tx = row.OutOctets;
  return ERROR_SUCCESS;
}
}
