// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <ras.h>
#include <raserror.h>
#include <map>
#include <memory>
#include <vector>
#include <utility>
#include "native_connect_guard_policy.h"
namespace moonroad {
namespace native_guard {
enum class Result { Clear, Residual, Conflict, Unknown };
struct MibFree { void operator()(void* p) const { if (p) FreeMibTable(p); } };
inline bool IsOwn(const MIB_IF_ROW2& row) {
  return CompareStringOrdinal(row.Alias, -1, L"MoonRoad-TUN", -1, TRUE) == CSTR_EQUAL;
}
inline Result RasGuard() {
  // Active native Windows VPNs, including connections without default routes.
  // No phonebook or credential data is returned to the caller.
  std::vector<RASCONNW> rows(1);
  for (unsigned attempt = 0; attempt < 3; ++attempt) {
    DWORD size = static_cast<DWORD>(rows.size() * sizeof(RASCONNW));
    DWORD count = 0;
    rows[0].dwSize = static_cast<DWORD>(sizeof(RASCONNW));
    const DWORD error = RasEnumConnectionsW(rows.data(), &size, &count);
    if (error == ERROR_BUFFER_TOO_SMALL) {
      if (!size || size > 1024U * 1024U) return Result::Unknown;
      rows.assign((size + sizeof(RASCONNW) - 1) / sizeof(RASCONNW), RASCONNW{});
      continue;
    }
    if (error || count > rows.size()) return Result::Unknown;
    for (DWORD i = 0; i < count; ++i) {
      // A VPN connection that is dialing or disconnecting is also a conflict.
      if (!rows[i].szDeviceType[0]) return Result::Unknown;
      if (CompareStringOrdinal(rows[i].szDeviceType, -1, L"vpn", -1, TRUE) == CSTR_EQUAL)
        return Result::Conflict;
    }
    return Result::Clear;
  }
  return Result::Unknown;
}
inline Result Inspect() {
  PMIB_IF_TABLE2 raw_if = nullptr;
  if (GetIfTable2(&raw_if) != NO_ERROR || !raw_if) return Result::Unknown;
  std::unique_ptr<MIB_IF_TABLE2, MibFree> interfaces(raw_if);
  std::map<ULONGLONG, const MIB_IF_ROW2*> by_luid;
  for (ULONG i = 0; i < raw_if->NumEntries; ++i) {
    const auto& row = raw_if->Table[i];
    if (!row.InterfaceLuid.Value || !by_luid.emplace(row.InterfaceLuid.Value, &row).second)
      return Result::Unknown;
    if (row.OperStatus != IfOperStatusUp) continue;
    if (IsOwn(row)) return Result::Residual;
    if (KnownVpnInterface(std::wstring(row.Alias) + L" " + row.Description)) return Result::Conflict;
  }
  PMIB_IPINTERFACE_TABLE raw_ip = nullptr;
  if (GetIpInterfaceTable(AF_UNSPEC, &raw_ip) != NO_ERROR || !raw_ip) return Result::Unknown;
  std::unique_ptr<MIB_IPINTERFACE_TABLE, MibFree> ip(raw_ip);
  using MetricKey = std::pair<ULONGLONG, ADDRESS_FAMILY>;
  std::map<MetricKey, const MIB_IPINTERFACE_ROW*> metrics;
  for (ULONG i = 0; i < raw_ip->NumEntries; ++i) {
    const auto& row = raw_ip->Table[i];
    if (!metrics.emplace(MetricKey{row.InterfaceLuid.Value, row.Family}, &row).second) return Result::Unknown;
  }
  PMIB_IPFORWARD_TABLE2 raw_routes = nullptr;
  if (GetIpForwardTable2(AF_UNSPEC, &raw_routes) != NO_ERROR || !raw_routes) return Result::Unknown;
  std::unique_ptr<MIB_IPFORWARD_TABLE2, MibFree> routes(raw_routes);
  struct VirtualRoute { ADDRESS_FAMILY family; bool is_default, known; std::uint64_t metric; };
  std::vector<VirtualRoute> virtual_routes;
  std::map<ADDRESS_FAMILY, std::uint64_t> best_physical;
  for (ULONG i = 0; i < raw_routes->NumEntries; ++i) {
    const auto& row = raw_routes->Table[i];
    const auto family = row.DestinationPrefix.Prefix.si_family;
    if (family != AF_INET && family != AF_INET6) return Result::Unknown;
    const bool wide = row.DestinationPrefix.PrefixLength <= 1;
    const auto iface = by_luid.find(row.InterfaceLuid.Value);
    if (iface == by_luid.end()) {
      if (wide || row.Protocol == MIB_IPPROTO_NETMGMT) return Result::Unknown;
      continue;
    }
    const auto& adapter = *iface->second;
    if (IsOwn(adapter)) {
      if (wide || row.Protocol == MIB_IPPROTO_NETMGMT) return Result::Residual;
      continue;
    }
    if (!wide || adapter.OperStatus != IfOperStatusUp) continue;
    const bool is_default = row.DestinationPrefix.PrefixLength == 0;
    const auto found = metrics.find({row.InterfaceLuid.Value, family});
    const bool known = found != metrics.end() && found->second->Connected;
    const auto metric = known ? static_cast<std::uint64_t>(row.Metric) + found->second->Metric : 0;
    // Use hardware-only comparators, same family, strictly better default.
    if (adapter.InterfaceAndOperStatusFlags.HardwareInterface) {
      if (known && is_default) {
        auto existing = best_physical.find(family);
        if (existing == best_physical.end() || metric < existing->second) best_physical[family] = metric;
      }
    } else virtual_routes.push_back({family, is_default, known, metric});
  }
  for (const auto& route : virtual_routes) {
    const auto best = best_physical.find(route.family);
    if (VirtualWideRouteBlocks(route.is_default, route.known, route.metric,
        best != best_physical.end(), best == best_physical.end() ? 0 : best->second)) return Result::Conflict;
  }
  return RasGuard();
}
inline const char* Reply() {
  switch (Inspect()) {
    case Result::Clear: return "OK GUARD 1\n";
    case Result::Residual: return "ERR GUARD RESIDUAL\n";
    case Result::Conflict: return "ERR GUARD CONFLICT\n";
    default: return "ERR GUARD UNKNOWN\n";
  }
}
}
}
