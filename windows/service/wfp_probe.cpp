// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include <winsock2.h>
#include <windows.h>
#include <rpc.h>
#include <initguid.h>
#include <fwpmu.h>
#include "wfp_probe.h"
#include <cstring>

namespace novalink {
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

// Fresh TCP socket for each observation. No payload, no remote host, no DNS.
DWORD ConnectLoopback(const sockaddr_in& address) {
  Socket client;
  client.value = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (client.value == INVALID_SOCKET) return static_cast<DWORD>(WSAGetLastError());
  u_long nonblocking = 1;
  if (ioctlsocket(client.value, FIONBIO, &nonblocking) == SOCKET_ERROR)
    return static_cast<DWORD>(WSAGetLastError());
  if (connect(client.value, reinterpret_cast<const sockaddr*>(&address),
              static_cast<int>(sizeof(address))) == 0) return ERROR_SUCCESS;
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
DWORD NewGuid(GUID& guid) {
  const RPC_STATUS status = UuidCreate(&guid);
  return status == RPC_S_OK ? ERROR_SUCCESS : static_cast<DWORD>(status);
}
// All four conditions must be present, exactly once, regardless of BFE order.
bool SameConditions(const FWPM_FILTER0& filter, const FWP_BYTE_BLOB& app, UINT16 port) {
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
             v.type == FWP_UINT32 && v.uint32 == kLoopback) bit = 2;
    else if (IsEqualGUID(c.fieldKey, FWPM_CONDITION_IP_REMOTE_PORT) &&
             v.type == FWP_UINT16 && v.uint16 == port) bit = 4;
    else if (IsEqualGUID(c.fieldKey, FWPM_CONDITION_IP_PROTOCOL) &&
             v.type == FWP_UINT8 && v.uint8 == IPPROTO_TCP) bit = 8;
    if (!bit || (mask & bit)) return false;
    mask |= bit;
  }
  return mask == 15;
}
}  // namespace

DWORD ProbeWfp(std::string& report) {
  report = "NovaLink WFP: begin (own executable, IPv4 loopback TCP only)\r\n";
  const auto log = [&](const char* step, DWORD value) {
    report += std::string("NovaLink WFP: ") + step + "=" + std::to_string(value) + "\r\n";
  };
  Winsock winsock;
  WSADATA data{};
  DWORD result = static_cast<DWORD>(WSAStartup(MAKEWORD(2, 2), &data));
  if (result) { log("winsock", result); return result; }
  winsock.started = true;
  Socket listener;
  listener.value = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (listener.value == INVALID_SOCKET) { result = static_cast<DWORD>(WSAGetLastError()); log("socket", result); return result; }
  BOOL exclusive = TRUE;
  sockaddr_in address{};
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(kLoopback);
  int length = static_cast<int>(sizeof(address));
  if (setsockopt(listener.value, SOL_SOCKET, SO_EXCLUSIVEADDRUSE,
                 reinterpret_cast<const char*>(&exclusive), static_cast<int>(sizeof(exclusive))) == SOCKET_ERROR ||
      bind(listener.value, reinterpret_cast<const sockaddr*>(&address), length) == SOCKET_ERROR ||
      getsockname(listener.value, reinterpret_cast<sockaddr*>(&address), &length) == SOCKET_ERROR ||
      listen(listener.value, 8) == SOCKET_ERROR) {
    result = static_cast<DWORD>(WSAGetLastError()); log("listener", result); return result;
  }
  const UINT16 port = ntohs(address.sin_port);
  if (!port || address.sin_addr.s_addr != htonl(kLoopback)) { log("listener", ERROR_INVALID_DATA); return ERROR_INVALID_DATA; }
  log("port", port);
  result = ConnectLoopback(address);
  log("baseline_connect", result);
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
  result = NewGuid(subkey);
  if (!result) result = NewGuid(filterkey);
  if (result) { log("guid", result); return result; }
  if (IsEqualGUID(subkey, filterkey)) { log("guid_collision", ERROR_INVALID_DATA); return ERROR_INVALID_DATA; }
  Engine observer, dynamic;
  FWPM_SESSION0 observer_session{};
  observer_session.txnWaitTimeoutInMSec = 3000;
  result = FwpmEngineOpen0(nullptr, RPC_C_AUTHN_WINNT, nullptr, &observer_session, &observer.value);
  log("observer_open", result);
  if (result) return result;
  wchar_t session_name[] = L"NovaLink WS05c2b23 dynamic smoke";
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
    wchar_t sub_name[] = L"NovaLink WS05c2b23 smoke sublayer";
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
    conditions[1].conditionValue.type = FWP_UINT32;
    conditions[1].conditionValue.uint32 = kLoopback;
    conditions[2].fieldKey = FWPM_CONDITION_IP_REMOTE_PORT;
    conditions[2].conditionValue.type = FWP_UINT16;
    conditions[2].conditionValue.uint16 = port;
    conditions[3].fieldKey = FWPM_CONDITION_IP_PROTOCOL;
    conditions[3].conditionValue.type = FWP_UINT8;
    conditions[3].conditionValue.uint8 = IPPROTO_TCP;
    wchar_t filter_name[] = L"NovaLink WS05c2b23 own loopback block";
    FWPM_FILTER0 filter{};
    filter.filterKey = filterkey;
    filter.displayData.name = filter_name;
    filter.layerKey = FWPM_LAYER_ALE_AUTH_CONNECT_V4;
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
        !IsEqualGUID(actual.value->layerKey, FWPM_LAYER_ALE_AUTH_CONNECT_V4) ||
        actual.value->action.type != FWP_ACTION_BLOCK ||
        (actual.value->flags & (FWPM_FILTER_FLAG_PERSISTENT | FWPM_FILTER_FLAG_BOOTTIME)) ||
        !SameConditions(*actual.value, *app.value, port))) result = ERROR_INVALID_DATA;
    log("filter_readback", result);
    if (result) break;
    const DWORD blocked = ConnectLoopback(address);
    log("blocked_connect", blocked);
    // A timeout, reset, or unrelated error is not proof of a WFP deny.
    if (blocked != WSAEACCES) result = ERROR_INVALID_DATA;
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
  const DWORD restored = ConnectLoopback(address);
  log("restored_connect", restored);
  if (!result && restored) result = restored;
  const DWORD observer_close = observer.Close();
  log("observer_close", observer_close);
  if (!result && observer_close) result = observer_close;
  log("result", result);
  return result;
}
}  // namespace novalink
