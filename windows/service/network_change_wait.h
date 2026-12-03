// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <initializer_list>
#include "network_engine_policy.h"
namespace moonroad {
// No callback observes or mutates controller state. All observations still
// run on the serialized service thread. Periodic fallback covers DNS, PnP,
// missed notifications and unavailable registration.
class NetworkChangeWait final {
 public:
  NetworkChangeWait() {
    event_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (!event_) return;
    if (NotifyIpInterfaceChange(AF_UNSPEC, OnInterface, event_, FALSE, &interface_) != NO_ERROR) interface_ = nullptr;
    if (NotifyUnicastIpAddressChange(AF_UNSPEC, OnAddress, event_, FALSE, &address_) != NO_ERROR) address_ = nullptr;
    if (NotifyRouteChange2(AF_UNSPEC, OnRoute, event_, FALSE, &route_) != NO_ERROR) route_ = nullptr;
  }
  ~NetworkChangeWait() {
    bool detached = true;
    for (HANDLE h : {interface_, address_, route_}) {
      if (h && CancelMibChangeNotify2(h) != NO_ERROR) detached = false;
    }
    // If deregistration unexpectedly fails, retain the event until process
    // exit rather than allowing a callback to signal a recycled handle.
    if (event_ && detached) CloseHandle(event_);
  }
  NetworkChangeWait(const NetworkChangeWait&) = delete;
  NetworkChangeWait& operator=(const NetworkChangeWait&) = delete;
  void Wait(HANDLE stop = nullptr) const {
    // The sample floor prevents a route-change storm from spinning the
    // service or turning the two-observation proof into one instant.
    if (stop) {
      if (WaitForSingleObject(stop, kSampleFloorMs) != WAIT_TIMEOUT) return;
    } else Sleep(kSampleFloorMs);
    constexpr DWORD remaining = kSampleFallbackMs - kSampleFloorMs;
    if (stop && event_) {
      HANDLE events[] = {stop, event_};
      (void)WaitForMultipleObjects(2, events, FALSE, remaining);
    } else if (stop) (void)WaitForSingleObject(stop, remaining);
    else if (event_) (void)WaitForSingleObject(event_, remaining);
    else Sleep(remaining);
  }
 private:
  static VOID CALLBACK OnInterface(PVOID context, PMIB_IPINTERFACE_ROW, MIB_NOTIFICATION_TYPE) { SetEvent(static_cast<HANDLE>(context)); }
  static VOID CALLBACK OnAddress(PVOID context, PMIB_UNICASTIPADDRESS_ROW, MIB_NOTIFICATION_TYPE) { SetEvent(static_cast<HANDLE>(context)); }
  static VOID CALLBACK OnRoute(PVOID context, PMIB_IPFORWARD_ROW2, MIB_NOTIFICATION_TYPE) { SetEvent(static_cast<HANDLE>(context)); }
  HANDLE event_ = nullptr, interface_ = nullptr, address_ = nullptr, route_ = nullptr;
};
}
