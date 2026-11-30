// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <rpc.h>
#include <initguid.h>
#include <fwpmu.h>
#include "wfp_probe.h"
#include <cstring>

namespace moonroad {
namespace {
struct Socket {
  SOCKET value = INVALID_SOCKET;
  ~Socket() { if (value != INVALID_SOCKET) closesocket(value); }
};
struct Winsock {
  bool started = false;
  ~Winsock() { if (started) WSACleanup(); }
};
struct Engine {
  HANDLE value = nullptr;
  DWORD Close() {
    if (!value) return ERROR_SUCCESS;
    const DWORD error = FwpmEngineClose0(value);
    if (!error) value = nullptr;
    return error;
  }
  ~Engine() { Close(); }
};
// BFE allocations have their own allocator.
template <class T> struct BfeMemory {
  T* value = nullptr;
  ~BfeMemory() {
    if (value) { void* raw = value; FwpmFreeMemory0(&raw); }
  }
};
constexpr UINT32 kLoopback = 0x7f000001U; // WFP IPv4 conditions are host order.
constexpr DWORD kNotFoundFilter = static_cast<DWORD>(FWP_E_FILTER_NOT_FOUND);
constexpr DWORD kNotFoundLayer = static_cast<DWORD>(FWP_E_SUBLAYER_NOT_FOUND);
// Dedicated test keys permit a separate read-only observer after process death.
// Never delete or reuse existing objects; creation fails if either key exists.
constexpr GUID kCrashSubKey = {0x1bedf04a, 0x272f, 0x400e, {0x98, 0x25, 0x71, 0x2e, 0x79, 0x99, 0x08, 0x52}};
constexpr GUID kCrashFilterKey = {0xfbca82ce, 0xc078, 0x4d0c, {0xa5, 0x0c, 0xf2, 0x74, 0xd6, 0xf0, 0x42, 0xcf}};

// Only an exclusive loopback listener, never a real resolver or remote host.
struct Endpoint {
  sockaddr_storage address{};
  int length = 0;
  int family = AF_INET;
  int protocol = IPPROTO_TCP;
  UINT16 port() const {
    return ntohs(family == AF_INET ? reinterpret_cast<const sockaddr_in*>(&address)->sin_port :
        reinterpret_cast<const sockaddr_in6*>(&address)->sin6_port);
  }
  const sockaddr* addr() const { return reinterpret_cast<const sockaddr*>(&address); }
};
Endpoint Loopback(int family, int protocol, UINT16 port) {
  Endpoint e;
  e.family = family; e.protocol = protocol;
  if (family == AF_INET) {
    auto& a = *reinterpret_cast<sockaddr_in*>(&e.address);
    a.sin_family = AF_INET; a.sin_port = htons(port); a.sin_addr.s_addr = htonl(kLoopback);
    e.length = static_cast<int>(sizeof(a));
  } else {
    auto& a = *reinterpret_cast<sockaddr_in6*>(&e.address);
    a.sin6_family = AF_INET6; a.sin6_port = htons(port); a.sin6_addr.u.Byte[15] = 1;
    e.length = static_cast<int>(sizeof(a));
  }
  return e;
}
DWORD CreateSocket(Socket& s, const Endpoint& e) {
  s.value = socket(e.family, e.protocol == IPPROTO_TCP ? SOCK_STREAM : SOCK_DGRAM, e.protocol);
  if (s.value == INVALID_SOCKET) return static_cast<DWORD>(WSAGetLastError());
  if (e.family == AF_INET6) {
    DWORD only = 1;
    if (setsockopt(s.value, IPPROTO_IPV6, IPV6_V6ONLY, reinterpret_cast<const char*>(&only),
        static_cast<int>(sizeof(only))) == SOCKET_ERROR) return static_cast<DWORD>(WSAGetLastError());
  }
  return ERROR_SUCCESS;
}
DWORD BindLoopback(Socket& s, Endpoint& e) {
  DWORD result = CreateSocket(s, e);
  if (result) return result;
  BOOL exclusive = TRUE;
  if (setsockopt(s.value, SOL_SOCKET, SO_EXCLUSIVEADDRUSE,
      reinterpret_cast<const char*>(&exclusive), static_cast<int>(sizeof(exclusive))) == SOCKET_ERROR ||
      bind(s.value, e.addr(), e.length) == SOCKET_ERROR ||
      getsockname(s.value, reinterpret_cast<sockaddr*>(&e.address), &e.length) == SOCKET_ERROR)
    return static_cast<DWORD>(WSAGetLastError());
  return e.port() ? ERROR_SUCCESS : ERROR_INVALID_DATA;
}
DWORD ListenLoopback(Socket& listener, Endpoint& e) {
  DWORD result = BindLoopback(listener, e);
  if (result) return result;
  if (e.protocol == IPPROTO_TCP && listen(listener.value, 8) == SOCKET_ERROR)
    return static_cast<DWORD>(WSAGetLastError());
  return ERROR_SUCCESS;
}
// Fresh sockets for every observation. UDP must actually arrive at the receiver;
// a timeout is not treated as proof of a WFP block.
DWORD TestLoopback(const Endpoint& endpoint, const Socket& listener, UINT16* attempted_port = nullptr) {
  if (attempted_port) *attempted_port = 0;
  Socket client;
  auto local = Loopback(endpoint.family, endpoint.protocol, 0);
  DWORD result = BindLoopback(client, local);
  if (result) return result;
  u_long nonblocking = 1;
  if (ioctlsocket(client.value, FIONBIO, &nonblocking) == SOCKET_ERROR)
    return static_cast<DWORD>(WSAGetLastError());
  if (endpoint.protocol == IPPROTO_UDP) {
    GUID marker{};
    if (UuidCreate(&marker) != RPC_S_OK) return ERROR_INVALID_DATA;
    const int size = static_cast<int>(sizeof(marker));
    if (attempted_port) *attempted_port = local.port();
    const int sent = sendto(client.value, reinterpret_cast<const char*>(&marker), size, 0,
                            endpoint.addr(), endpoint.length);
    if (sent == SOCKET_ERROR) return static_cast<DWORD>(WSAGetLastError());
    if (sent != size) return ERROR_INVALID_DATA;
    fd_set readable;
    FD_ZERO(&readable); FD_SET(listener.value, &readable);
    timeval timeout{2, 0};
    const int ready = select(0, &readable, nullptr, nullptr, &timeout);
    if (ready == SOCKET_ERROR) return static_cast<DWORD>(WSAGetLastError());
    if (!ready) return WSAETIMEDOUT;
    GUID received{};
    Endpoint peer = Loopback(endpoint.family, endpoint.protocol, 0);
    const int got = recvfrom(listener.value, reinterpret_cast<char*>(&received), size, 0,
                            reinterpret_cast<sockaddr*>(&peer.address), &peer.length);
    if (got == SOCKET_ERROR) return static_cast<DWORD>(WSAGetLastError());
    return got == size && peer.port() == local.port() && IsEqualGUID(marker, received)
        ? ERROR_SUCCESS : ERROR_INVALID_DATA;
  }
  // No stream data is transferred; abortive close avoids lingering test TCP
  // connections on the fixed port between consecutive service runs.
  linger close_mode{1, 0};
  if (setsockopt(client.value, SOL_SOCKET, SO_LINGER,
      reinterpret_cast<const char*>(&close_mode), static_cast<int>(sizeof(close_mode))) == SOCKET_ERROR)
    return static_cast<DWORD>(WSAGetLastError());
  if (attempted_port) *attempted_port = local.port();
  if (connect(client.value, endpoint.addr(), endpoint.length) == 0) return ERROR_SUCCESS;
  const int error = WSAGetLastError();
  if (error != WSAEWOULDBLOCK) return static_cast<DWORD>(error);
  fd_set writable, failed;
  FD_ZERO(&writable); FD_ZERO(&failed);
  FD_SET(client.value, &writable); FD_SET(client.value, &failed);
  timeval timeout{2, 0};
  const int ready = select(0, nullptr, &writable, &failed, &timeout);
  if (ready == SOCKET_ERROR) return static_cast<DWORD>(WSAGetLastError());
  if (ready == 0) return WSAETIMEDOUT;
  int status = 0;
  int length = static_cast<int>(sizeof(status));
  if (getsockopt(client.value, SOL_SOCKET, SO_ERROR,
                 reinterpret_cast<char*>(&status), &length) == SOCKET_ERROR)
    return static_cast<DWORD>(WSAGetLastError());
  if (status == 0 && !FD_ISSET(client.value, &writable)) return ERROR_INVALID_DATA;
  return static_cast<DWORD>(status);
}
// Read existing BFE diagnostic events only. The filter ID is freshly assigned
// for this case; the source port and time window identify this specific send.
// Do not enable event collection or change any global BFE settings.
DWORD ObserveUdpDrop(HANDLE engine, UINT64 filter_id, FWP_BYTE_BLOB& app,
                     const Endpoint& endpoint, UINT16 local_port, FILETIME start) {
  if (!filter_id || !local_port || endpoint.protocol != IPPROTO_UDP)
    return ERROR_INVALID_DATA;
  FWPM_FILTER_CONDITION0 condition{};
  condition.fieldKey = FWPM_CONDITION_ALE_APP_ID;
  condition.matchType = FWP_MATCH_EQUAL;
  condition.conditionValue.type = FWP_BYTE_BLOB_TYPE;
  condition.conditionValue.byteBlob = &app;
  constexpr UINT32 required = FWPM_NET_EVENT_FLAG_IP_VERSION_SET |
      FWPM_NET_EVENT_FLAG_IP_PROTOCOL_SET | FWPM_NET_EVENT_FLAG_LOCAL_PORT_SET |
      FWPM_NET_EVENT_FLAG_REMOTE_PORT_SET;
  // Each enumeration is a snapshot of already logged events. Retry briefly
  // for delivery lag, with a bounded number of pages and no foreign data logged.
  for (unsigned attempt = 0; attempt < 5; ++attempt) {
    FWPM_NET_EVENT_ENUM_TEMPLATE0 query{};
    query.startTime = start;
    GetSystemTimeAsFileTime(&query.endTime);
    if (CompareFileTime(&query.endTime, &start) < 0) return ERROR_INVALID_DATA;
    query.numFilterConditions = 1;
    query.filterCondition = &condition;
    HANDLE enumeration = nullptr;
    DWORD status = FwpmNetEventCreateEnumHandle0(engine, &query, &enumeration);
    if (status) return status;
    bool found = false;
    for (unsigned page = 0; page < 8 && !found; ++page) {
      BfeMemory<FWPM_NET_EVENT0*> events;
      UINT32 count = 0;
      status = FwpmNetEventEnum0(engine, enumeration, 64, &events.value, &count);
      if (status) break;
      if (count && !events.value) { status = ERROR_INVALID_DATA; break; }
      for (UINT32 i = 0; i < count; ++i) {
        const auto* event = events.value[i];
        if (!event || event->type != FWPM_NET_EVENT_TYPE_CLASSIFY_DROP ||
            !event->classifyDrop || event->classifyDrop->filterId != filter_id) continue;
        const auto& h = event->header;
        if ((h.flags & required) == required &&
            h.ipVersion == (endpoint.family == AF_INET ? FWP_IP_VERSION_V4 : FWP_IP_VERSION_V6) &&
            h.ipProtocol == IPPROTO_UDP && h.localPort == local_port &&
            h.remotePort == endpoint.port() && CompareFileTime(&h.timeStamp, &start) >= 0 &&
            CompareFileTime(&h.timeStamp, &query.endTime) <= 0) {
          found = true;
          break;
        }
      }
      if (count < 64) break;
    }
    const DWORD destroy = FwpmNetEventDestroyEnumHandle0(engine, enumeration);
    if (status) return status;
    if (destroy) return destroy;
    if (found) return ERROR_SUCCESS;
    if (attempt < 4) Sleep(200);
  }
  return ERROR_NOT_FOUND;
}
DWORD NewGuid(GUID& guid) {
  const RPC_STATUS status = UuidCreate(&guid);
  return status == RPC_S_OK ? ERROR_SUCCESS : static_cast<DWORD>(status);
}
// All four conditions must be present, exactly once, regardless of BFE order.
bool SameConditions(const FWPM_FILTER0& filter, const FWP_BYTE_BLOB& app, const Endpoint& endpoint) {
  FWP_BYTE_ARRAY16 loop6{}; loop6.byteArray16[15] = 1;
  if (filter.numFilterConditions != 4 || !filter.filterCondition) return false;
  unsigned mask = 0;
  for (UINT32 i = 0; i < filter.numFilterConditions; ++i) {
    const auto& c = filter.filterCondition[i];
    if (c.matchType != FWP_MATCH_EQUAL) return false;
    const auto& v = c.conditionValue;
    unsigned bit = 0;
    if (IsEqualGUID(c.fieldKey, FWPM_CONDITION_ALE_APP_ID) &&
        v.type == FWP_BYTE_BLOB_TYPE && v.byteBlob && v.byteBlob->data &&
        app.data && v.byteBlob->size == app.size &&
        std::memcmp(v.byteBlob->data, app.data, app.size) == 0) bit = 1;
    else if (IsEqualGUID(c.fieldKey, FWPM_CONDITION_IP_REMOTE_ADDRESS) &&
             ((endpoint.family == AF_INET && v.type == FWP_UINT32 && v.uint32 == kLoopback) ||
              (endpoint.family == AF_INET6 && v.type == FWP_BYTE_ARRAY16_TYPE && v.byteArray16 &&
               std::memcmp(v.byteArray16->byteArray16, loop6.byteArray16, 16) == 0))) bit = 2;
    else if (IsEqualGUID(c.fieldKey, FWPM_CONDITION_IP_REMOTE_PORT) &&
             v.type == FWP_UINT16 && v.uint16 == endpoint.port()) bit = 4;
    else if (IsEqualGUID(c.fieldKey, FWPM_CONDITION_IP_PROTOCOL) &&
             v.type == FWP_UINT8 && v.uint8 == endpoint.protocol) bit = 8;
    if (!bit || (mask & bit)) return false;
    mask |= bit;
  }
  return mask == 15;
}

DWORD ProbeCase(std::string& report, int family, int protocol, CrashHold hold = nullptr, void* context = nullptr) {
  report += std::string("MoonRoad WFP DNS: case=") + (family == AF_INET ? "IPv4" : "IPv6") +
      (protocol == IPPROTO_TCP ? " TCP\r\n" : " UDP\r\n");
  const auto log = [&](const char* step, DWORD value) {
    report += std::string("MoonRoad WFP DNS: ") + step + "=" + std::to_string(value) + "\r\n";
  };
  Socket listener, control;
  auto address = Loopback(family, protocol, hold ? 0 : 53);
  auto other = Loopback(family, protocol, 0);
  DWORD result = ListenLoopback(listener, address);
  log("dns_listener", result);
  if (result) return result;
  result = ListenLoopback(control, other);
  log("control_listener", result);
  if (result) return result;
  if ((!hold && address.port() != 53) || address.port() == other.port() || other.port() == 53) return ERROR_INVALID_DATA;
  log("dns_port", address.port()); log("control_port", other.port());
  result = TestLoopback(address, listener);
  log("baseline_dns", result);
  if (result) return result;
  result = TestLoopback(other, control);
  log("baseline_control", result);
  if (result) return result;

  wchar_t module[32768]{};
  const DWORD count = GetModuleFileNameW(nullptr, module, 32768);
  if (!count || count >= 32768) { log("module", ERROR_INVALID_DATA); return ERROR_INVALID_DATA; }
  BfeMemory<FWP_BYTE_BLOB> app;
  result = FwpmGetAppIdFromFileName0(module, &app.value);
  log("app_id", result);
  if (result) return result;
  if (!app.value || !app.value->data || !app.value->size) { log("app_id_valid", ERROR_INVALID_DATA); return ERROR_INVALID_DATA; }

  GUID subkey{}, filterkey{};
  if (hold) { subkey = kCrashSubKey; filterkey = kCrashFilterKey; }
  else { result = NewGuid(subkey); if (!result) result = NewGuid(filterkey); }
  if (result) { log("guid", result); return result; }
  if (IsEqualGUID(subkey, filterkey)) { log("guid_collision", ERROR_INVALID_DATA); return ERROR_INVALID_DATA; }
  Engine observer, dynamic;
  FWPM_SESSION0 observer_session{};
  observer_session.txnWaitTimeoutInMSec = 3000;
  result = FwpmEngineOpen0(nullptr, RPC_C_AUTHN_WINNT, nullptr, &observer_session, &observer.value);
  log("observer_open", result);
  if (result) return result;
  wchar_t session_name[] = L"MoonRoad isolated dynamic WFP smoke";
  FWPM_SESSION0 session{};
  session.displayData.name = session_name;
  session.flags = FWPM_SESSION_FLAG_DYNAMIC;
  session.txnWaitTimeoutInMSec = 3000;
  result = FwpmEngineOpen0(nullptr, RPC_C_AUTHN_WINNT, nullptr, &session, &dynamic.value);
  log("dynamic_open", result);
  if (result) return result;

  // Never modify or delete existing objects. Fresh keys, no provider, no
  // persistent/boot-time flags. A failed add is a failed test.
  bool sub_added = false, filter_added = false;
  UINT64 id = 0;
  do {
    wchar_t sub_name[] = L"MoonRoad isolated smoke sublayer";
    FWPM_SUBLAYER0 sub{};
    sub.subLayerKey = subkey;
    sub.displayData.name = sub_name;
    sub.weight = 0x100;
    result = FwpmSubLayerAdd0(dynamic.value, &sub, nullptr);
    log("sublayer_add", result);
    if (result) break;
    sub_added = true;
    FWPM_FILTER_CONDITION0 conditions[4]{};
    for (auto& c : conditions) c.matchType = FWP_MATCH_EQUAL;
    conditions[0].fieldKey = FWPM_CONDITION_ALE_APP_ID;
    conditions[0].conditionValue.type = FWP_BYTE_BLOB_TYPE;
    conditions[0].conditionValue.byteBlob = app.value;
    conditions[1].fieldKey = FWPM_CONDITION_IP_REMOTE_ADDRESS;
    FWP_BYTE_ARRAY16 loop6{};
    loop6.byteArray16[15] = 1;
    if (family == AF_INET) {
      conditions[1].conditionValue.type = FWP_UINT32;
      conditions[1].conditionValue.uint32 = kLoopback;
    } else {
      conditions[1].conditionValue.type = FWP_BYTE_ARRAY16_TYPE;
      conditions[1].conditionValue.byteArray16 = &loop6;
    }
    conditions[2].fieldKey = FWPM_CONDITION_IP_REMOTE_PORT;
    conditions[2].conditionValue.type = FWP_UINT16;
    conditions[2].conditionValue.uint16 = address.port();
    conditions[3].fieldKey = FWPM_CONDITION_IP_PROTOCOL;
    conditions[3].conditionValue.type = FWP_UINT8;
    conditions[3].conditionValue.uint8 = static_cast<UINT8>(protocol);
    wchar_t filter_name[] = L"MoonRoad isolated own loopback port block";
    FWPM_FILTER0 filter{};
    filter.filterKey = filterkey;
    filter.displayData.name = filter_name;
    filter.layerKey = family == AF_INET ? FWPM_LAYER_ALE_AUTH_CONNECT_V4 : FWPM_LAYER_ALE_AUTH_CONNECT_V6;
    filter.subLayerKey = subkey;
    filter.weight.type = FWP_EMPTY;
    filter.numFilterConditions = 4;
    filter.filterCondition = conditions;
    filter.action.type = FWP_ACTION_BLOCK;
    result = FwpmFilterAdd0(dynamic.value, &filter, nullptr, &id);
    log("filter_add", result);
    if (result) break;
    filter_added = true;
    BfeMemory<FWPM_SUBLAYER0> actual_sub;
    result = FwpmSubLayerGetByKey0(observer.value, &subkey, &actual_sub.value);
    if (!result && (!actual_sub.value || !IsEqualGUID(actual_sub.value->subLayerKey, subkey) ||
                    (actual_sub.value->flags & FWPM_SUBLAYER_FLAG_PERSISTENT))) result = ERROR_INVALID_DATA;
    log("sublayer_readback", result);
    if (result) break;
    BfeMemory<FWPM_FILTER0> actual;
    result = FwpmFilterGetById0(observer.value, id, &actual.value);
    if (!result && (!actual.value || !IsEqualGUID(actual.value->filterKey, filterkey) ||
        !IsEqualGUID(actual.value->subLayerKey, subkey) ||
        !IsEqualGUID(actual.value->layerKey, filter.layerKey) ||
        actual.value->action.type != FWP_ACTION_BLOCK ||
        (actual.value->flags & (FWPM_FILTER_FLAG_PERSISTENT | FWPM_FILTER_FLAG_BOOTTIME)) ||
        !SameConditions(*actual.value, *app.value, address))) result = ERROR_INVALID_DATA;
    log("filter_readback", result);
    if (result) break;
    FILETIME start{};
    GetSystemTimeAsFileTime(&start);
    UINT16 attempted_port = 0;
    const DWORD blocked = TestLoopback(address, listener, &attempted_port);
    log("blocked_dns", blocked);
    log("blocked_source_port", attempted_port);
    // UDP send can succeed locally even when the datagram is discarded.
    // Accept a UDP timeout only with an independently matching BFE drop.
    if (!attempted_port) result = ERROR_INVALID_DATA;
    else if (blocked == WSAEACCES) result = ERROR_SUCCESS;
    else if (protocol == IPPROTO_UDP && blocked == WSAETIMEDOUT) {
      result = ObserveUdpDrop(observer.value, id, *app.value, address, attempted_port, start);
      log("udp_drop_event", result);
    } else result = ERROR_INVALID_DATA;
    const DWORD allowed = TestLoopback(other, control);
    log("allowed_control", allowed);
    if (!result && allowed) result = allowed;
    if (!result && hold) { result = hold(context); log("crash_hold", result); }
  } while (false);

  const DWORD close = dynamic.Close();
  log("dynamic_close", close);
  if (!result && close) result = close;
  // Independent session checks absence by key, never deletes foreign objects.
  if (filter_added) {
    BfeMemory<FWPM_FILTER0> remaining;
    const DWORD get = FwpmFilterGetByKey0(observer.value, &filterkey, &remaining.value);
    log("filter_absent", get == kNotFoundFilter ? 1 : 0);
    log("filter_lookup", get);
    if (!result && get != kNotFoundFilter) result = get ? get : ERROR_BUSY;
  }
  if (sub_added) {
    BfeMemory<FWPM_SUBLAYER0> remaining;
    const DWORD get = FwpmSubLayerGetByKey0(observer.value, &subkey, &remaining.value);
    log("sublayer_absent", get == kNotFoundLayer ? 1 : 0);
    log("sublayer_lookup", get);
    if (!result && get != kNotFoundLayer) result = get ? get : ERROR_BUSY;
  }
  const DWORD restored = TestLoopback(address, listener);
  log("restored_dns", restored);
  if (!result && restored) result = restored;
  const DWORD observer_close = observer.Close();
  log("observer_close", observer_close);
  if (!result && observer_close) result = observer_close;
  log("case_result", result);
  return result;
}
}  // namespace

DWORD ObserveCrashWfp(bool expected_present) {
  Engine observer;
  FWPM_SESSION0 session{};
  session.txnWaitTimeoutInMSec = 3000;
  DWORD result = FwpmEngineOpen0(nullptr, RPC_C_AUTHN_WINNT, nullptr, &session, &observer.value);
  if (result) return result;
  BfeMemory<FWPM_FILTER0> filter;
  BfeMemory<FWPM_SUBLAYER0> sub;
  const DWORD f = FwpmFilterGetByKey0(observer.value, &kCrashFilterKey, &filter.value);
  const DWORD s = FwpmSubLayerGetByKey0(observer.value, &kCrashSubKey, &sub.value);
  if (expected_present) {
    if (f || s || !filter.value || !sub.value ||
        !IsEqualGUID(filter.value->subLayerKey, kCrashSubKey) ||
        filter.value->action.type != FWP_ACTION_BLOCK ||
        (filter.value->flags & (FWPM_FILTER_FLAG_PERSISTENT | FWPM_FILTER_FLAG_BOOTTIME)) ||
        (sub.value->flags & FWPM_SUBLAYER_FLAG_PERSISTENT)) return ERROR_INVALID_DATA;
  } else if (f != kNotFoundFilter || s != kNotFoundLayer) {
    return f && f != kNotFoundFilter ? f : (s && s != kNotFoundLayer ? s : ERROR_BUSY);
  }
  return observer.Close();
}

DWORD ProbeCrashWfp(std::string& report, CrashHold hold, void* context) {
  if (!hold) return ERROR_INVALID_PARAMETER;
  report = "MoonRoad crash WFP: begin (own executable, IPv4 loopback TCP, ephemeral port)\r\n";
  DWORD result = ObserveCrashWfp(false);
  if (result) return result;
  Winsock winsock;
  WSADATA data{};
  result = static_cast<DWORD>(WSAStartup(MAKEWORD(2, 2), &data));
  if (!result) {
    winsock.started = true;
    result = ProbeCase(report, AF_INET, IPPROTO_TCP, hold, context);
  }
  report += "MoonRoad crash WFP: result=" + std::to_string(result) + "\r\n";
  return result;
}

DWORD ProbeWfp(std::string& report) {
  report = "MoonRoad WFP DNS: begin (own executable, loopback port 53 only)\r\n";
  Winsock winsock;
  WSADATA data{};
  DWORD result = static_cast<DWORD>(WSAStartup(MAKEWORD(2, 2), &data));
  if (!result) {
    winsock.started = true;
    const int families[] = {AF_INET, AF_INET6};
    const int protocols[] = {IPPROTO_TCP, IPPROTO_UDP};
    unsigned passed = 0;
    for (const int family : families) {
      for (const int protocol : protocols) {
        result = ProbeCase(report, family, protocol);
        if (result) break;
        ++passed;
      }
      if (result) break;
    }
    report += "MoonRoad WFP DNS: passed=" + std::to_string(passed) + "\r\n";
  }
  report += "MoonRoad WFP DNS: result=" + std::to_string(result) + "\r\n";
  return result;
}
}  // namespace moonroad
