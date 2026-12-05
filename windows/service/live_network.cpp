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
#include "recovery_policy.h"
#include "network_engine_policy.h"

namespace moonroad {
namespace {
constexpr wchar_t kAlias[] = L"MoonRoad-TUN";
struct Snapshot {
  bool present = false, up = false, reused_luid = false, exact_identity = false;
  bool known_renamed = false;
  NetworkConflictEvidence conflicts;
  std::set<ULONGLONG> foreign_interfaces;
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
DWORD DnsSnapshot(Snapshot& s, ULONGLONG luid, ULONGLONG old_luid = 0) {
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
      if (old_luid && a->Luid.Value == old_luid) return ERROR_NOT_READY;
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
DWORD Read(LiveNetwork& target, Snapshot& s, bool discover, bool cleanup = false) {
  PMIB_IF_TABLE2 ifs = nullptr;
  DWORD error = GetIfTable2(&ifs);
  if (error) return error;
  ULONGLONG new_luid = 0;
#ifdef MOONROAD_SERVICE_CANDIDATE
  // A fresh creation is allowed only after the previous instance was
  // proven inert. A LUID transition is committed only after all tables
  // have been checked, including the old LUID's residual resources.
  if (discover && target.restarting_retired && target.luid) {
    ULONG alias_count = 0;
    const MIB_IF_ROW2* candidate = nullptr;
    bool old_present = false;
    for (ULONG i = 0; i < ifs->NumEntries; ++i) {
      const auto& row = ifs->Table[i];
      old_present |= row.InterfaceLuid.Value == target.luid;
      if (CompareStringOrdinal(row.Alias, -1, kAlias, -1, TRUE) == CSTR_EQUAL) {
        ++alias_count; candidate = &row;
      }
    }
    if (candidate && alias_count == 1 && !old_present &&
        candidate->InterfaceLuid.Value && candidate->InterfaceLuid.Value != target.luid &&
        IsEqualGUID(candidate->InterfaceGuid, target.guid)) {
      if (candidate->OperStatus != IfOperStatusUp || Pnp(target.guid) != CR_SUCCESS) {
        FreeMibTable(ifs); return ERROR_NOT_READY;
      }
      new_luid = candidate->InterfaceLuid.Value;
    }
  }
#endif
  for (ULONG i = 0; i < ifs->NumEntries; ++i) {
    const auto& row = ifs->Table[i];
    const bool alias = CompareStringOrdinal(row.Alias, -1, kAlias, -1, TRUE) == CSTR_EQUAL;
    const auto tracked_luid = new_luid ? new_luid : target.luid;
    const bool same_luid = tracked_luid && row.InterfaceLuid.Value == tracked_luid;
    const bool same_guid = target.luid && IsEqualGUID(row.InterfaceGuid, target.guid);
    const bool tracked = same_luid || same_guid;
    const bool branded = CompareStringOrdinal(row.Alias, 8, L"MoonRoad", 8, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(row.Alias, 8, L"NovaLink", 8, TRUE) == CSTR_EQUAL;
    if (!alias && !tracked) {
      if (branded) s.conflicts.branded = true;
      else if (row.InterfaceLuid.Value) s.foreign_interfaces.insert(row.InterfaceLuid.Value);
      continue;
    }
    if (!alias && !s.reused_luid && cleanup && same_luid && !same_guid &&
        MayRecognizeReusedLuid(cleanup, target.identity_verified, same_luid,
            same_guid, branded, !IsEqualGUID(row.InterfaceGuid, GUID{}),
            Pnp(target.guid) == CR_NO_SUCH_DEVNODE)) {
      s.reused_luid = true;
      s.foreign_interfaces.insert(row.InterfaceLuid.Value);
      continue;
    }
    const bool luid_mismatch = tracked_luid && row.InterfaceLuid.Value != tracked_luid;
    const bool guid_mismatch = tracked_luid && !IsEqualGUID(row.InterfaceGuid, target.guid);
    const bool known_renamed = MayObserveKnownRenamedRow(cleanup,
        discover && target.restarting_retired, target.identity_verified,
        same_luid, same_guid, !IsEqualGUID(row.InterfaceGuid, GUID{}),
        s.present || s.reused_luid, new_luid != 0, alias);
    if (s.present || (!alias && !known_renamed) || luid_mismatch || guid_mismatch) {
      target.identity_conflict = IdentityConflictBits(s.present, !alias,
          luid_mismatch, guid_mismatch, false, target.restarting_retired);
      FreeMibTable(ifs); return ERROR_DUP_NAME;
    }
    // Do not follow a renamed foreign interface or adopt a new pair.
    // Finish scanning the table even for a known renamed row: a duplicate
    // or ambiguous identity elsewhere must still be rejected.
    if (known_renamed) {
      s.known_renamed = true;
      target.identity_conflict = IdentityConflictBits(false, true, false,
          false, false, target.restarting_retired);
    }
    s.present = true; s.up = row.OperStatus == IfOperStatusUp; s.oper = static_cast<ULONG>(row.OperStatus);
    s.exact_identity = alias && same_luid && same_guid && !IsEqualGUID(row.InterfaceGuid, GUID{});
    if (discover && !target.luid) { target.luid = row.InterfaceLuid.Value; target.guid = row.InterfaceGuid; }
  }
  FreeMibTable(ifs);
  if (s.reused_luid && s.present) {
    target.identity_conflict = IdentityConflictBits(false, false, false, false,
        true, target.restarting_retired);
    return ERROR_DUP_NAME;
  }
  // Startup can only succeed after the exact alias returns. No address,
  // route, DNS, PnP or readiness proof is inferred from this sample.
  if (discover && s.known_renamed) return ERROR_NOT_READY;
  // During cleanup continue through every resource table for this verified
  // pair, even while Windows reports another alias.
  // Retain the old GUID/LUID for future samples, but do not attribute
  // resources of the newly verified foreign interface to that old device.
  const auto own_luid = s.reused_luid ? 0ULL : (new_luid ? new_luid : target.luid);
  PMIB_UNICASTIPADDRESS_TABLE ips = nullptr;
  error = GetUnicastIpAddressTable(AF_UNSPEC, &ips);
  if (error) return error;
  for (ULONG i = 0; i < ips->NumEntries; ++i) {
    const auto& row = ips->Table[i];
    if (new_luid && row.InterfaceLuid.Value == target.luid) { FreeMibTable(ips); return ERROR_NOT_READY; }
    if (own_luid && row.InterfaceLuid.Value == own_luid) {
      ++s.addresses;
      if (row.DadState == IpDadStatePreferred) {
        s.ip4 |= row.OnLinkPrefixLength == 30 && Prefix(row.Address, AF_INET, "10.254.253.1", 32);
        s.ip6 |= row.OnLinkPrefixLength == 64 && Prefix(row.Address, AF_INET6, "fd42:6e6f:7661::1", 128);
      }
    } else {
      if (Overlap(row.Address, row.Address.si_family == AF_INET ? 32U : 128U))
        s.conflicts.RecordOverlap(s.foreign_interfaces.count(row.InterfaceLuid.Value) != 0 &&
            !(s.reused_luid && row.InterfaceLuid.Value == target.luid));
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
    if (new_luid && row.InterfaceLuid.Value == target.luid) { FreeMibTable(rt); return ERROR_NOT_READY; }
    if (own_luid && row.InterfaceLuid.Value == own_luid) {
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
      if (Overlap(p.Prefix, p.PrefixLength))
        s.conflicts.RecordOverlap(s.foreign_interfaces.count(row.InterfaceLuid.Value) != 0 &&
            !(s.reused_luid && row.InterfaceLuid.Value == target.luid));
      std::string key = Key(p.Prefix), next = Key(row.NextHop);
      if (key.empty() || next.empty()) { FreeMibTable(rt); return ERROR_INVALID_DATA; }
      key.push_back(static_cast<char>(p.PrefixLength)); key += next;
      key.append(reinterpret_cast<const char*>(&row.Metric), sizeof(row.Metric));
      s.other_routes[row.InterfaceLuid.Value].push_back(std::move(key));
    }
  }
  FreeMibTable(rt);
  Sort(s.other_routes); Sort(s.other_addresses);
  error = DnsSnapshot(s, own_luid, new_luid ? target.luid : 0);
  if (!error && new_luid) {
    if (!MayRebindFreshInstance(target.restarting_retired, s.present,
        s.exact_identity, true, new_luid != 0, s.up,
        Pnp(target.guid) == CR_SUCCESS, true)) return ERROR_NOT_READY;
    // The old identity cannot silently become a foreign interface: every
    // old resource table was clean and the new instance has the same GUID.
    target.luid = new_luid;
    target.identity_verified = true;
    target.restarting_retired = false;
  }
  return error;
}
bool InactiveOperStatus(const Snapshot& s) {
  return s.oper == IfOperStatusDown || s.oper == IfOperStatusNotPresent;
}
bool InactiveRow(const LiveNetwork& network, const Snapshot& s, bool pnp_clean) {
  return s.present && MayAcceptInactiveRow(network.identity_verified,
      s.exact_identity || s.known_renamed, InactiveOperStatus(s), pnp_clean, !s.routes,
      !s.addresses, !s.dns, !s.conflicts.BlocksCleanup());
}
}
DWORD LiveNetwork::Preflight(const RetiredIdentity* retired) {
  *this = {};
  if (retired) {
    if (!retired->luid || IsEqualGUID(retired->guid, GUID{})) return ERROR_INVALID_DATA;
    luid = retired->luid; guid = retired->guid; identity_verified = true;
  }
  Snapshot s;
  const DWORD error = Read(*this, s, false, retired != nullptr);
  if (error) return error;
  if (s.conflicts.BlocksConnect()) return ERROR_ALREADY_EXISTS;
  if (retired) {
    const bool pnp_absent = Pnp(guid) == CR_NO_SUCH_DEVNODE;
    if (!pnp_absent || s.routes || s.addresses || s.dns) return ERROR_BUSY;
    // A renamed but inert row can prove prior cleanup, not new admission.
    // Wait until it is absent or has the exact expected alias again.
    if (s.present && !MayStartAfterRetiredRow(identity_verified, s.exact_identity,
        InactiveOperStatus(s), pnp_absent, !s.routes, !s.addresses, !s.dns,
        !s.conflicts.BlocksConnect())) return ERROR_BUSY;
    restarting_retired = s.present;
    if (!s.present) { luid = 0; guid = {}; identity_verified = false; }
  } else if (s.present) return ERROR_ALREADY_EXISTS;
  baseline = std::move(s.other_dns);
  baseline_routes = std::move(s.other_routes); baseline_addresses = std::move(s.other_addresses);
  baseline_set = true;
  return ERROR_SUCCESS;
}
// Read-only absence check; do not capture a new baseline or adopt an adapter.
// Foreign routes on enumerated non-branded interfaces may block READY but
// are not evidence of residual MoonRoad resources.
DWORD LiveNetwork::CheckIdle(const RetiredIdentity* retired, bool* retained_row) {
  if (retained_row) *retained_row = false;
  LiveNetwork idle;
  if (retired) {
    if (!retired->luid || IsEqualGUID(retired->guid, GUID{})) return ERROR_INVALID_DATA;
    idle.luid = retired->luid;
    idle.guid = retired->guid;
    idle.identity_verified = true;
  }
  Snapshot s;
  const DWORD error = Read(idle, s, false, retired != nullptr);
  if (error) return error;
  if (s.conflicts.BlocksCleanup()) return ERROR_ALREADY_EXISTS;
  if (!retired) return s.present ? ERROR_ALREADY_EXISTS : ERROR_SUCCESS;
  // Keep checking the retired identity even when its MIB row is absent:
  // routes, addresses, DNS or the PnP device could still be present.
  const bool pnp_clean = Pnp(idle.guid) == CR_NO_SUCH_DEVNODE;
  if (!pnp_clean || s.routes || s.addresses || s.dns) return ERROR_BUSY;
  if (s.present && !InactiveRow(idle, s, pnp_clean)) return ERROR_BUSY;
  if (retained_row) *retained_row = s.present;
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
DWORD LiveNetwork::Observe(bool active, bool* baseline_changed, DWORD* cleanup_reason) {
  cleanup_retained_row = false;
  identity_conflict = 0;
  if (baseline_changed) *baseline_changed = false;
  if (cleanup_reason) *cleanup_reason = SnapshotFailure;
  if (!baseline_set) return ERROR_INVALID_DATA;
  Snapshot s;
#ifdef MOONROAD_SERVICE_CANDIDATE
  // Never discover/adopt a new alias during cleanup. The old identity is
  // retained until absence has been confirmed twice by the controller.
  const DWORD error = Read(*this, s, active, !active);
#else
  const DWORD error = Read(*this, s, true);
#endif
  if (error) return error;
  if (active) {
    if (cleanup_reason) *cleanup_reason = 0;
    const bool pnp_ready = s.present && Pnp(guid) == CR_SUCCESS;
    if (pnp_ready) identity_verified = true;
    // No configured DNS is expected for selective IP capture. The only
    // exception is the bounded set of Windows legacy IPv6 defaults above.
    // Reject every other DNS address, and retain the exact route checks.
    const bool dns_ready = plan.selective ? s.dns == s.legacy_dns : s.dns == 2 && s.d1 && s.d2;
    const bool ready = s.present && s.up && s.ip4 && s.ip6 && RoutesReady(s, plan) && dns_ready &&
        !s.conflicts.BlocksConnect() && identity_verified && pnp_ready;
    if (ready) restarting_retired = false;
    return ready ? ERROR_SUCCESS : ERROR_NOT_READY;
  }
  const bool pnp_clean = !luid || Pnp(guid) == CR_NO_SUCH_DEVNODE;
#ifdef MOONROAD_SERVICE_CANDIDATE
  // Caller already confirmed the owned process stopped. Only the exact
  // verified, fully inert row is eligible; keep the PnP/resource checks.
  const bool retained = InactiveRow(*this, s, pnp_clean);
  const bool offline = !s.present || retained;
  const bool conflict = s.conflicts.BlocksCleanup();
#else
  const bool offline = !s.present || (identity_verified && luid && InactiveOperStatus(s));
  const bool conflict = s.conflicts.BlocksConnect();
#endif
  DWORD reason = 0;
  if (!offline) {
    reason |= AdapterPresent;
#ifdef MOONROAD_SERVICE_CANDIDATE
    if (!InactiveOperStatus(s)) reason |= AdapterNotConfirmedDown;
    if (!identity_verified || !(s.exact_identity || s.known_renamed)) reason |= AdapterIdentityUnverified;
#endif
  }
  if (!pnp_clean) reason |= PnpPresentOrUnknown;
  if (s.routes) reason |= RoutesRemain;
  if (s.addresses) reason |= AddressesRemain;
  if (s.dns) reason |= DnsRemain;
  if (conflict) reason |= Conflict;
  if (cleanup_reason) *cleanup_reason = reason;
  if (reason) return ERROR_BUSY;
  const bool baseline_matches = s.other_dns == baseline && s.other_routes == baseline_routes &&
      s.other_addresses == baseline_addresses;
#ifdef MOONROAD_SERVICE_CANDIDATE
  cleanup_retained_row = retained;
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
