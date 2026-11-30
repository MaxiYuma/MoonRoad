// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <cfgmgr32.h>
#include <objbase.h>
#include "tun_probe.h"
#include "wfp_probe.h"
#include "process_job.h"
#include "pipe_io.h"
#include <string>
#include <cstring>
#include <cstdio>
#include <algorithm>
#include <map>
#include <vector>
#include <utility>

namespace moonroad {
namespace {
constexpr wchar_t kTestAlias[] = L"MoonRoad-WS05c2c-TUN";
constexpr wchar_t kWfpDnsAlias[] = L"MoonRoad-WS05c2b4-TUN";
constexpr wchar_t kWfpAlias[] = L"MoonRoad-WS05c2b23-TUN";
constexpr wchar_t kDnsAlias[] = L"MoonRoad-WS05c2b1-TUN";
constexpr wchar_t kRouteAlias[] = L"MoonRoad-WS05c2a-TUN";
constexpr wchar_t kPreviousAlias[] = L"MoonRoad-WS05c11-TUN";
constexpr wchar_t kOldAlias[] = L"MoonRoad-WS05c-TUN";
constexpr wchar_t kAppAlias[] = L"MoonRoad-TUN";
constexpr ULONGLONG kCleanupTimeoutMs = 20000;
constexpr ULONGLONG kStableAbsentMs = 1000;

using DnsMap = std::map<ULONGLONG, std::vector<std::string>>;

struct Snapshot {
  bool present = false;
  bool up = false;
  bool default_route = false;
  bool app_present = false;
  NET_LUID luid{};
  GUID guid{};
  bool alias_matches = false;
  bool tracked_route = false;
  ULONG tracked_route_count = 0;
  ULONG oper_status = 0;
  ULONG interface_index = 0;
  bool ipv4 = false, ipv6 = false, route4 = false, route6 = false;
  bool collision = false;
  ULONG tracked_address_count = 0;
  bool dns4 = false, dns6 = false;
  bool other_dns_changed = false, dns_collision = false;
  ULONG tracked_dns_count = 0;
  DnsMap other_dns;
  bool NetworkReady() const {
    return present && up && ipv4 && ipv6 && route4 && route6 &&
        !default_route && !app_present && !collision;
  }
  bool DnsAssigned() const {
    return dns4 && dns6 && tracked_dns_count == 2;
  }
  bool Ready() const {
    return NetworkReady() && DnsAssigned() && !other_dns_changed && !dns_collision;
  }
};

// The fixed literals must match the synthetic JSON in process_job.cpp.
// Compare binary addresses; never trust a localized interface display string.
bool MatchPrefix(const SOCKADDR_INET& address, ADDRESS_FAMILY family,
                 const char* literal, unsigned int bits) {
  if (address.si_family != family || (family != AF_INET && family != AF_INET6) ||
      bits > (family == AF_INET ? 32U : 128U)) return false;
  unsigned char expected[16]{};
  if (InetPtonA(family, literal, expected) != 1) return false;
  const auto* actual = family == AF_INET
      ? reinterpret_cast<const unsigned char*>(&address.Ipv4.sin_addr)
      : reinterpret_cast<const unsigned char*>(&address.Ipv6.sin6_addr);
  const unsigned int whole = bits / 8, remainder = bits % 8;
  if (std::memcmp(actual, expected, whole) != 0) return false;
  if (remainder == 0) return true;
  const unsigned int mask = (0xffU << (8U - remainder)) & 0xffU;
  return (actual[whole] & mask) == (expected[whole] & mask);
}
bool MatchAddress(const SOCKADDR_INET& address, ADDRESS_FAMILY family,
                  const char* literal) {
  return MatchPrefix(address, family, literal, family == AF_INET ? 32U : 128U);
}
// Refuse existing entries overlapping our narrow test networks. Broad system
// routes outside the documentation blocks are intentionally not a collision.
bool TestOverlap(const SOCKADDR_INET& address, unsigned int bits) {
  if (address.si_family == AF_INET && bits >= 24 && bits <= 32)
    return MatchPrefix(address, AF_INET, "192.0.2.0", std::min(bits, 30U)) ||
           MatchPrefix(address, AF_INET, "198.51.100.254", bits);
  if (address.si_family == AF_INET6 && bits >= 32 && bits <= 128)
    return MatchPrefix(address, AF_INET6, "2001:db8:1::", std::min(bits, 64U)) ||
           MatchPrefix(address, AF_INET6, "2001:db8:2::254", bits);
  return false;
}

// Read the effective adapter DNS server lists, not the registry. The map is
// kept in memory only; the log contains counts/booleans, never other DNS IPs.
DWORD ReadDns(Snapshot& state, ULONGLONG target, const DnsMap* baseline) {
  ULONG size = 15 * 1024;
  std::vector<unsigned char> buffer;
  DWORD error = ERROR_BUFFER_OVERFLOW;
  constexpr ULONG flags = GAA_FLAG_INCLUDE_ALL_INTERFACES | GAA_FLAG_SKIP_UNICAST |
      GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_FRIENDLY_NAME;
  for (int attempt = 0; attempt < 3; ++attempt) {
    if (size == 0 || size > 1024 * 1024) return ERROR_INVALID_DATA;
    buffer.resize(size);
    error = GetAdaptersAddresses(AF_UNSPEC, flags, nullptr,
        reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buffer.data()), &size);
    if (error != ERROR_BUFFER_OVERFLOW) break;
  }
  if (error != ERROR_SUCCESS) return error;
  for (auto* adapter = reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buffer.data());
       adapter != nullptr; adapter = adapter->Next) {
    const ULONGLONG luid = adapter->Luid.Value;
    const bool ours = target != 0 && luid == target;
    for (auto* dns = adapter->FirstDnsServerAddress; dns != nullptr; dns = dns->Next) {
      const auto* sa = dns->Address.lpSockaddr;
      const int length = dns->Address.iSockaddrLength;
      if (!sa || length < static_cast<int>(sizeof(sa->sa_family))) return ERROR_INVALID_DATA;
      SOCKADDR_INET address{};
      std::string key;
      if (sa->sa_family == AF_INET && length >= static_cast<int>(sizeof(SOCKADDR_IN))) {
        std::memcpy(&address.Ipv4, sa, sizeof(SOCKADDR_IN));
        key = "4";
        key.append(reinterpret_cast<const char*>(&address.Ipv4.sin_addr), sizeof(IN_ADDR));
      } else if (sa->sa_family == AF_INET6 && length >= static_cast<int>(sizeof(SOCKADDR_IN6))) {
        std::memcpy(&address.Ipv6, sa, sizeof(SOCKADDR_IN6));
        key = "6";
        key.append(reinterpret_cast<const char*>(&address.Ipv6.sin6_addr), sizeof(IN6_ADDR));
        key.append(reinterpret_cast<const char*>(&address.Ipv6.sin6_scope_id), sizeof(ULONG));
      } else {
        return ERROR_INVALID_DATA;
      }
      const bool v4 = MatchAddress(address, AF_INET, "198.51.100.254");
      const bool v6 = MatchAddress(address, AF_INET6, "2001:db8:2::254");
      if (ours) {
        ++state.tracked_dns_count;
        state.dns4 |= v4;
        state.dns6 |= v6;
      } else {
        if (!luid) return ERROR_INVALID_DATA;
        state.dns_collision |= v4 || v6;
        state.other_dns[luid].push_back(std::move(key));
      }
    }
  }
  if (baseline) state.other_dns_changed = state.other_dns != *baseline;
  return ERROR_SUCCESS;
}

// Read-only IP Helper calls: do not create/delete routes or alter adapters.
DWORD ReadSnapshot(Snapshot& state, NET_LUID tracked = {}, const DnsMap* baseline = nullptr,
                   const GUID* expected_guid = nullptr) {
  state = {};
  PMIB_IF_TABLE2 interfaces = nullptr;
  DWORD error = GetIfTable2(&interfaces);
  if (error != NO_ERROR) return error;
  for (ULONG i = 0; i < interfaces->NumEntries; ++i) {
    const auto& row = interfaces->Table[i];
    if (CompareStringOrdinal(row.Alias, -1, kAppAlias, -1, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(row.Alias, 8, L"NovaLink", 8, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(row.Alias, -1, kWfpDnsAlias, -1, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(row.Alias, -1, kWfpAlias, -1, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(row.Alias, -1, kDnsAlias, -1, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(row.Alias, -1, kRouteAlias, -1, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(row.Alias, -1, kOldAlias, -1, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(row.Alias, -1, kPreviousAlias, -1, TRUE) == CSTR_EQUAL)
      state.app_present = true;
    const bool alias_matches =
        CompareStringOrdinal(row.Alias, -1, kTestAlias, -1, TRUE) == CSTR_EQUAL;
    const bool luid_matches = tracked.Value != 0 && row.InterfaceLuid.Value == tracked.Value;
    const bool guid_matches = expected_guid && IsEqualGUID(row.InterfaceGuid, *expected_guid);
    if (!alias_matches && !luid_matches && !guid_matches) continue;
    if (state.present) {
      FreeMibTable(interfaces);
      return ERROR_DUP_NAME;
    }
    state.present = true;
    state.up = row.OperStatus == IfOperStatusUp;
    state.oper_status = static_cast<ULONG>(row.OperStatus);
    state.interface_index = row.InterfaceIndex;
    state.luid = row.InterfaceLuid;
    state.guid = row.InterfaceGuid;
    state.alias_matches = alias_matches;
  }
  FreeMibTable(interfaces);
  const ULONGLONG target = tracked.Value != 0 ? tracked.Value : state.luid.Value;
  PMIB_UNICASTIPADDRESS_TABLE addresses = nullptr;
  error = GetUnicastIpAddressTable(AF_UNSPEC, &addresses);
  if (error != NO_ERROR) return error;
  for (ULONG i = 0; i < addresses->NumEntries; ++i) {
    const auto& row = addresses->Table[i];
    const bool ours = target != 0 && row.InterfaceLuid.Value == target;
    const bool v4 = MatchAddress(row.Address, AF_INET, "192.0.2.1");
    const bool v6 = MatchAddress(row.Address, AF_INET6, "2001:db8:1::1");
    if (ours) {
      ++state.tracked_address_count;
      if (row.DadState == IpDadStatePreferred) {
        state.ipv4 |= v4 && row.OnLinkPrefixLength == 30;
        state.ipv6 |= v6 && row.OnLinkPrefixLength == 64;
      }
    } else if (TestOverlap(row.Address, row.Address.si_family == AF_INET ? 32U : 128U)) {
      state.collision = true;
    }
  }
  FreeMibTable(addresses);
  PMIB_IPFORWARD_TABLE2 routes = nullptr;
  error = GetIpForwardTable2(AF_UNSPEC, &routes);
  if (error != NO_ERROR) return error;
  for (ULONG i = 0; i < routes->NumEntries; ++i) {
    const auto& row = routes->Table[i];
    // No default or split-default route is acceptable on the probe adapter.
    // Treat any /1 conservatively as forbidden, regardless of prefix.
    const auto& prefix = row.DestinationPrefix;
    const bool r4 = prefix.PrefixLength == 32 &&
        MatchAddress(prefix.Prefix, AF_INET, "198.51.100.254");
    const bool r6 = prefix.PrefixLength == 128 &&
        MatchAddress(prefix.Prefix, AF_INET6, "2001:db8:2::254");
    if (target != 0 && row.InterfaceLuid.Value == target) {
      state.route4 |= r4;
      state.route6 |= r6;
      state.tracked_route = true;
      ++state.tracked_route_count;
    } else if (TestOverlap(prefix.Prefix, prefix.PrefixLength)) {
      state.collision = true;
    }
    if (state.present && row.InterfaceLuid.Value == state.luid.Value &&
        row.DestinationPrefix.PrefixLength <= 1)
      state.default_route = true;
  }
  FreeMibTable(routes);
  return ReadDns(state, target, baseline);
}
// A Wintun software device in this pinned test has an instance ID formed
// from its interface GUID. Prove that mapping while the device is live;
// do not interpret a generic PnP error as absence.
CONFIGRET LocateTestDevice(const GUID& guid) {
  if (IsEqualGUID(guid, GUID{})) return CR_INVALID_DATA;
  wchar_t text[39]{};
  if (StringFromGUID2(guid, text, 39) != 39) return CR_INVALID_DATA;
  std::wstring id = L"SWD\\WINTUN\\";
  id += text;
  DEVINST node = 0;
  return CM_Locate_DevNodeW(&node, id.data(), CM_LOCATE_DEVNODE_NORMAL);
}

bool CleanNetworkResources(const Snapshot& state) {
  return !state.tracked_route && !state.tracked_address_count && !state.tracked_dns_count &&
      !state.default_route && !state.collision && !state.dns_collision &&
      !state.other_dns_changed && !state.app_present;
}

// Only the crash fixture may accept a non-operational MIB row. A present
// device, unknown PnP status, mismatched identity, or any resources is a fail.
bool CrashOffline(const Snapshot& state, NET_LUID tracked, const GUID& guid,
                  CONFIGRET pnp) {
  if (!tracked.Value || IsEqualGUID(guid, GUID{}) || pnp != CR_NO_SUCH_DEVNODE ||
      !CleanNetworkResources(state)) return false;
  if (!state.present) return true;
  return state.alias_matches && state.luid.Value == tracked.Value &&
      IsEqualGUID(state.guid, guid) && !state.up &&
      (state.oper_status == IfOperStatusDown || state.oper_status == IfOperStatusNotPresent);
}

// Append bounded diagnostic fields. Use a separate protected state log while Xray owns tun-probe.log.
// The controller has already validated the protected parent and log ACLs.
DWORD AppendDiagnostic(const std::string& text, bool crash_state = false) {
  wchar_t module[32768]{};
  const DWORD count = GetModuleFileNameW(nullptr, module, 32768);
  if (!count || count >= 32768) return ERROR_INVALID_DATA;
  std::wstring path(module, count);
  const auto slash = path.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return ERROR_INVALID_NAME;
  path.resize(slash);
  path += crash_state ? L"\\crash-state.log" : L"\\tun-probe.log";
  Handle log(CreateFileW(path.c_str(), FILE_APPEND_DATA | FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
  if (!log.valid()) return GetLastError();
  BY_HANDLE_FILE_INFORMATION info{};
  if (GetFileType(log.get()) != FILE_TYPE_DISK ||
      !GetFileInformationByHandle(log.get(), &info) || info.nNumberOfLinks != 1 ||
      (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)))
    return ERROR_ACCESS_DENIED;
  DWORD written = 0;
  if (!WriteFile(log.get(), text.data(), static_cast<DWORD>(text.size()), &written, nullptr))
    return GetLastError();
  return written == text.size() ? ERROR_SUCCESS : ERROR_WRITE_FAULT;
}

std::string SnapshotLine(const Snapshot& state, ULONGLONG elapsed, const char* phase = "cleanup") {
  return std::string("MoonRoad ") + phase + ": ms=" + std::to_string(elapsed) +
      " present=" + std::to_string(state.present) +
      " oper=" + std::to_string(state.oper_status) +
      " index=" + std::to_string(state.interface_index) +
      " luid=" + std::to_string(state.luid.Value) +
      " tracked_routes=" + std::to_string(state.tracked_route_count) +
      " tracked_addresses=" + std::to_string(state.tracked_address_count) +
      " ipv4=" + std::to_string(state.ipv4) +
      " ipv6=" + std::to_string(state.ipv6) +
      " route4=" + std::to_string(state.route4) +
      " route6=" + std::to_string(state.route6) +
      " default_route=" + std::to_string(state.default_route) +
      " collision=" + std::to_string(state.collision) +
      " dns4=" + std::to_string(state.dns4) +
      " dns6=" + std::to_string(state.dns6) +
      " tracked_dns=" + std::to_string(state.tracked_dns_count) +
      " other_dns_changed=" + std::to_string(state.other_dns_changed) +
      " dns_collision=" + std::to_string(state.dns_collision) + "\r\n";
}
struct CrashContext {
  ProcessJob& job;
  const Snapshot& active;
  DWORD exit_code = STILL_ACTIVE;
  bool observed_exit = false;
};
// The external admin harness selects which of the two owned processes to kill.
// No command endpoint, input files, or arbitrary process IDs are accepted here.
DWORD HoldForCrash(void* raw) {
  auto& context = *static_cast<CrashContext*>(raw);
  DWORD code = STILL_ACTIVE;
  if (context.job.Wait(0, code) != ERROR_TIMEOUT) return ERROR_PROCESS_ABORTED;
  const DWORD log = AppendDiagnostic(SnapshotLine(context.active, 0, "crash-active") +
      "MoonRoad crash: READY\r\n", true);
  if (log) return log;
  const DWORD wait = context.job.Wait(45000, context.exit_code);
  if (wait) return wait;
  context.observed_exit = true;
  return context.exit_code != 0 ? ERROR_SUCCESS : ERROR_PROCESS_ABORTED;
}
}  // namespace

DWORD ObserveCrashNetwork(ULONGLONG luid, const GUID& guid, bool expected_present) {
  if (!luid) return ERROR_INVALID_PARAMETER;
  NET_LUID tracked{};
  tracked.Value = luid;
  Snapshot state{};
  const DWORD error = ReadSnapshot(state, tracked, nullptr, &guid);
  if (error) return error;
  const CONFIGRET pnp = LocateTestDevice(guid);
  const DWORD result = expected_present
      ? (state.Ready() && state.alias_matches && state.luid.Value == luid &&
         IsEqualGUID(state.guid, guid) && pnp == CR_SUCCESS ? ERROR_SUCCESS : ERROR_INVALID_DATA)
      : (CrashOffline(state, tracked, guid, pnp) ? ERROR_SUCCESS : ERROR_BUSY);
  std::printf("%s", SnapshotLine(state, 0, "crash-observer").c_str());
  std::printf("MoonRoad crash observer: pnp_cr=%lu residual_if_row=%d\n",
      static_cast<unsigned long>(pnp), state.present ? 1 : 0);
  return result;
}

// Read-only test preflight. A down row with no PnP device or resources is
// eligible for waiting, never for reuse or removal. All other collisions fail.
DWORD ObserveCrashPreflight() {
  Snapshot state{};
  const DWORD error = ReadSnapshot(state);
  if (error) return error;
  if (state.app_present || state.collision || state.dns_collision) return ERROR_ALREADY_EXISTS;
  if (!state.present) return ERROR_SUCCESS;
  const CONFIGRET pnp = LocateTestDevice(state.guid);
  std::printf("%s", SnapshotLine(state, 0, "preflight").c_str());
  std::printf("MoonRoad preflight: pnp_cr=%lu\n", static_cast<unsigned long>(pnp));
  return CrashOffline(state, state.luid, state.guid, pnp) ? ERROR_BUSY : ERROR_ALREADY_EXISTS;
}

DWORD ProbeTunAdapter() {
  Snapshot state{};
  DWORD error = ReadSnapshot(state);
  if (error != ERROR_SUCCESS) return error;
  // Never reuse an existing adapter or interfere with the regular client.
  if (state.present || state.app_present || state.collision || state.dns_collision) {
    const CONFIGRET pnp = state.present ? LocateTestDevice(state.guid) : CR_INVALID_DATA;
    const DWORD log = AppendDiagnostic(SnapshotLine(state, 0, "preflight") +
        "MoonRoad preflight: app_present=" + std::to_string(state.app_present) +
        " pnp_cr=" + std::to_string(pnp) + " result=183\r\n", true);
    return log ? log : ERROR_ALREADY_EXISTS;
  }
  const DnsMap baseline = state.other_dns;
  DWORD result = ERROR_TIMEOUT;
  Snapshot active{};
  const ULONGLONG ready_start = GetTickCount64();
  ULONGLONG active_elapsed = 0;
  ULONG pending_dns_unidentified = 0, pending_dns_identified = 0;
  NET_LUID observed{};
  DWORD graceful = ERROR_NOT_READY, graceful_exit = STILL_ACTIVE, stopped = ERROR_NOT_READY;
  bool expected_crash = false;
  GUID verified_guid{};
  {
    ProcessJob job;
    error = job.Start(ProcessMode::XrayTunProbe);
    if (error != ERROR_SUCCESS) return error;
    const ULONGLONG deadline = GetTickCount64() + 12000;
    while (GetTickCount64() < deadline) {
      DWORD exit_code = 0;
      error = job.Wait(0, exit_code);
      if (error != ERROR_TIMEOUT) {
        result = error == ERROR_SUCCESS ? ERROR_PROCESS_ABORTED : error;
        break;
      }
      error = ReadSnapshot(state, observed, &baseline);
      if (error != ERROR_SUCCESS) { result = error; break; }
      if (state.present) {
        if (observed.Value != 0 && observed.Value != state.luid.Value) {
          result = ERROR_INVALID_DATA;
          break;
        }
        observed = state.luid;
      }
      active = state;
      active_elapsed = GetTickCount64() - ready_start;
      if (state.default_route || state.app_present || state.collision) {
        result = ERROR_INVALID_DATA;
        break;
      }
      // GetIfTable2 and GetAdaptersAddresses are separate, non-atomic reads.
      // During Wintun creation, a DNS entry may precede identification of its
      // LUID in the interface table. Do not interrupt Xray on that sample.
      // All DNS checks remain mandatory on two complete, identified snapshots;
      // incomplete configuration never passes and the original deadline applies.
      const bool configured = state.NetworkReady() && state.DnsAssigned();
      if (!configured && (state.other_dns_changed || state.dns_collision)) {
        if (observed.Value == 0) ++pending_dns_unidentified;
        else ++pending_dns_identified;
      }
      if (configured) {
        const bool first_ready = state.Ready();
        // Ensure the child has not exited immediately after adapter creation.
        error = job.Wait(300, exit_code);
        if (error != ERROR_TIMEOUT) {
          result = error == ERROR_SUCCESS ? ERROR_PROCESS_ABORTED : error;
          break;
        }
        error = ReadSnapshot(state, observed, &baseline);
        active = state;
        active_elapsed = GetTickCount64() - ready_start;
        result = error != ERROR_SUCCESS ? error :
            (first_ready && state.Ready() && state.luid.Value == observed.Value
                 ? ERROR_SUCCESS : ERROR_INVALID_DATA);
        break;
      }
      Sleep(100);
    }
    if (result == ERROR_SUCCESS) {
      const CONFIGRET pnp = LocateTestDevice(active.guid);
      if (!active.alias_matches || pnp != CR_SUCCESS) result = ERROR_INVALID_DATA;
      else verified_guid = active.guid;
      const DWORD log = AppendDiagnostic("MoonRoad crash: active_pnp_cr=" +
          std::to_string(pnp) + "\r\n", true);
      if (log && !result) result = log;
    }
    if (result == ERROR_SUCCESS) {
      CrashContext context{job, active};
      std::string report;
      result = ProbeCrashWfp(report, HoldForCrash, &context);
      expected_crash = context.observed_exit && context.exit_code != 0;
      const DWORD log = AppendDiagnostic(report + "MoonRoad crash: xray_exit=" +
          std::to_string(context.exit_code) + " observed=" +
          std::to_string(context.observed_exit) + "\r\n", true);
      if (log && !result) result = log;
      if (!expected_crash && !result) result = ERROR_INVALID_DATA;
    }
    // Prefer graceful cleanup even if the readiness check failed after
    // the child started. Preserve the first failure; the Job is the fallback.
    DWORD current_exit = STILL_ACTIVE;
    const DWORD current_wait = job.Wait(0, current_exit);
    if (current_wait == ERROR_TIMEOUT) {
      graceful = job.RequestGracefulStop(5000, graceful_exit);
      if (result == ERROR_SUCCESS) {
        if (graceful != ERROR_SUCCESS) result = graceful;
        else if (graceful_exit != 0) result = ERROR_PROCESS_ABORTED;
      }
    } else {
      if (expected_crash && current_wait == ERROR_SUCCESS) graceful_exit = current_exit;
      if (current_wait != ERROR_SUCCESS && !result) result = current_wait;
      if (result == ERROR_SUCCESS && !expected_crash) result = ERROR_PROCESS_ABORTED;
    }
    // Close only our Job, even after a normal exit. Never touch other Xray.
    stopped = job.Stop(3000);
    if (stopped != ERROR_SUCCESS && result == ERROR_SUCCESS) result = stopped;
  } // Destructor closes remaining handles and the private console.
  const std::string summary = "\r\n" + SnapshotLine(active, active_elapsed, "active") +
      "MoonRoad DNS startup: pending_unidentified=" + std::to_string(pending_dns_unidentified) +
      " pending_identified=" + std::to_string(pending_dns_identified) + "\r\n" +
      "MoonRoad crash: expected_xray_exit=" + std::to_string(expected_crash) + "\r\n" +
      "MoonRoad shutdown: graceful_status=" + std::to_string(graceful) +
      " child_exit=" + std::to_string(graceful_exit) +
      " job_stop=" + std::to_string(stopped) +
      " result=" + std::to_string(result) +
      " observed_luid=" + std::to_string(observed.Value) + "\r\n";
  error = AppendDiagnostic(summary);
  if (error != ERROR_SUCCESS) return error;
  // A crash can leave a down MIB row after the exact PnP device disappears.
  // Distinguish operational cleanup from full table removal. Never remove
  // devices/routes; the strict pre-start gate above remains unchanged.
  const ULONGLONG cleanup_start = GetTickCount64();
  const ULONGLONG cleanup_deadline = cleanup_start + kCleanupTimeoutMs;
  ULONGLONG next_log = 0;
  ULONGLONG absent_since = 0;
  do {
    error = ReadSnapshot(state, observed, &baseline, expected_crash ? &verified_guid : nullptr);
    if (error != ERROR_SUCCESS) return error;
    const ULONGLONG elapsed = GetTickCount64() - cleanup_start;
    const CONFIGRET pnp = expected_crash ? LocateTestDevice(verified_guid) : CR_INVALID_DATA;
    const bool offline = expected_crash && CrashOffline(state, observed, verified_guid, pnp);
    if (elapsed >= next_log) {
      error = AppendDiagnostic(SnapshotLine(state, elapsed) +
          "MoonRoad cleanup: pnp_cr=" + std::to_string(pnp) +
          " offline=" + std::to_string(offline) + "\r\n");
      if (error != ERROR_SUCCESS) return error;
      next_log = elapsed + 1000;
    }
    if (state.present && observed.Value == 0) {
      observed = state.luid;
    }
    const bool clean = expected_crash ? offline : (!state.present && CleanNetworkResources(state));
    if (!clean) {
      absent_since = 0;
      if (state.present && observed.Value != state.luid.Value)
        return ERROR_INVALID_DATA;
    } else {
      const ULONGLONG now = GetTickCount64();
      if (absent_since == 0) absent_since = now;
      if (now - absent_since >= kStableAbsentMs) {
        const char* outcome = state.present ? "MoonRoad cleanup: stable offline; residual_if_row=1; result=" :
            "MoonRoad cleanup: stable absence; result=";
        error = AppendDiagnostic(std::string(outcome) + std::to_string(result) + "\r\n");
        if (error != ERROR_SUCCESS) return error;
        return result;
      }
    }
    Sleep(100);
  } while (GetTickCount64() < cleanup_deadline);
  error = AppendDiagnostic(SnapshotLine(state, GetTickCount64() - cleanup_start) +
      "MoonRoad cleanup: timeout\r\n");
  return error == ERROR_SUCCESS ? ERROR_BUSY : error;
}
}  // namespace moonroad
