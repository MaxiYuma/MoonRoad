// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "recovery_policy.h"
#include "async_wire.h"
#include "async_live_controller.h"
#include <atomic>
#include <thread>
#include "network_engine_policy.h"
#include "native_connect_guard_policy.h"
#include <iostream>
namespace {
struct AsyncFixtureState { std::atomic<bool> release{false}; std::atomic<unsigned> calls{0}; };
struct AsyncFixturePlatform {
  using Stop = AsyncFixtureState*;
  static std::uint64_t Now() { return 100; }
  static void Scrub(char* b, std::size_t n) { volatile char* p=b; while(n--) *p++=0; }
};
struct AsyncFixtureController {
  AsyncFixtureState* state;
  explicit AsyncFixtureController(AsyncFixtureState* s): state(s) {}
  void Tick() {}
  int Shutdown(){ return 0; }
  std::string Dispatch(const moonroad::SessionIdentity& id,std::string_view req,std::uint64_t) {
    if(req=="OWNER 1\n") return id.session==1 ? "OK OWNER 1 SELF\n" : "OK OWNER 1 OTHER\n";
    if(req=="PROFILE 1\nfixture" || req=="DISCONNECT 1\n") {
      ++state->calls;
      while(!state->release.load()) std::this_thread::sleep_for(std::chrono::milliseconds(1));
      return req=="DISCONNECT 1\n" ? "OK DISCONNECT 1\n" : "OK CONNECT 1\n";
    }
    return "ERR REQUEST\n";
  }
};
bool AsyncFixture() {
  using namespace moonroad;
  AsyncFixtureState state;
  AsyncLiveController<AsyncFixtureController,AsyncFixturePlatform> engine(&state);
  struct Release { AsyncFixtureState& s; ~Release(){s.release=true;} } release_on_exit{state};
  SessionIdentity a{},b{}; a.sid_size=b.sid_size=8; a.session=1; b.session=2; a.logon_low=b.logon_low=1;
  if(engine.Dispatch(b,"PROFILE 2\nfixture",100)!="ERR OWNER\n")return false;
  if(engine.Dispatch(a,"PROFILE 2\nfixture",100)!="OK START 1 101\n")return false;
  if(engine.Dispatch(a,"RESULT 1 101\n",100)!="OK PENDING 1\n" ||
     engine.Dispatch(b,"RESULT 1 101\n",100)!="ERR OWNER\n" ||
     engine.Dispatch(a,"RESULT 1 100\n",100)!="ERR RESULT\n" ||
     engine.Dispatch(a,"STATUS 1\n",100)!="OK STATUS 1 CONNECTING\n" ||
     engine.Dispatch(a,"DISCONNECT 2\n",100)!="ERR BUSY\n")return false;
  state.release=true;
  std::string result;
  for(int n=0;n<2000;++n){result=engine.Dispatch(a,"RESULT 1 101\n",100);if(result!="OK PENDING 1\n")break;std::this_thread::sleep_for(std::chrono::milliseconds(1));}
  if(result!="OK CONNECT 1\n" || state.calls!=1)return false;
  state.release=false;
  if(engine.Dispatch(a,"DISCONNECT 2\n",100)!="OK START 1 102\n" ||
     engine.Dispatch(a,"STATUS 1\n",100)!="OK STATUS 1 DISCONNECTING\n" ||
     engine.Dispatch(a,"RESULT 1 101\n",100)!="ERR RESULT\n")return false;
  state.release=true;
  for(int n=0;n<2000;++n){result=engine.Dispatch(a,"RESULT 1 102\n",100);if(result!="OK PENDING 1\n")break;std::this_thread::sleep_for(std::chrono::milliseconds(1));}
  return result=="OK DISCONNECT 1\n" && state.calls==2 && engine.Shutdown()==0;
}
}
int main() {
  using namespace moonroad;
  if(!AsyncFixture()) return 90;
  std::cout << "PASS: NE2 async operation ownership, busy state, receipt and completion\n";
  { // Async receipt wire format and admission policy.
    std::uint64_t id=0;
    if (!IsResultRequest("RESULT 1 1\n",id) || id!=1 ||
        !IsResultRequest("RESULT 1 18446744073709551615\n",id) || id!=UINT64_MAX ||
        IsResultRequest("RESULT 1 18446744073709551616\n",id) ||
        IsResultRequest("RESULT 1 01\n",id) || IsResultRequest("RESULT 1 0\n",id) ||
        IsResultRequest("RESULT 1 2 extra\n",id) || IsResultRequest("RESULT 1 2",id) ||
        !IsAsyncProfile("PROFILE 2\nabc") || IsAsyncProfile("PROFILE 1\nabc") ||
        !IsAsyncDisconnect("DISCONNECT 2\n") || IsAsyncDisconnect("DISCONNECT 1\n") ||
        !MayQueueOperation(true,"OK OWNER 1 SELF\n") || MayQueueOperation(true,"OK OWNER 1 FREE\n") ||
        !MayQueueOperation(false,"OK OWNER 1 FREE\n") || MayQueueOperation(false,"OK OWNER 1 OTHER\n")) return 1;
  }

  moonroad::RecoveryPolicy p;
  p.Reset(100);
  if (p.BeginSample(599) || !p.BeginSample(600) || p.Record(true)) return 1;
  if (p.BeginSample(1099) || !p.BeginSample(4100) || p.Record(false)) return 2;
  if (!p.BeginSample(6100) || p.Record(true)) return 3;
  if (!p.BeginSample(8100) || !p.Record(true)) return 4;
  p.Reset(8100);
  if (!p.BeginSample(10100) || p.Record(true)) return 5;
  if (p.BeginSample(1) || !p.BeginSample(2001) || p.Record(true)) return 6;
  if (!p.BeginSample(4001) || !p.Record(true)) return 7;
  p.Reset(4001);
  for (std::uint64_t t = 6001; t <= 20001; t += 2000)
    if (!p.BeginSample(t) || p.Record(false)) return 8;
  p.Reset(100);
  if (p.BeginSample(599) || !p.BeginSample(600) || p.Record(true)) return 32;
  if (p.BeginSample(1099) || !p.BeginSample(1100) || !p.Record(true)) return 33;
  p.Reset(100);
  if (!p.BeginSample(8100) || p.Record(false)) return 34;
  if (p.BeginSample(8600) || p.BeginSample(10099) || !p.BeginSample(10100)) return 35;
  if (p.Record(true) || p.BeginSample(12099) || !p.BeginSample(12100) || !p.Record(true)) return 36;
  // Normal cleanup and drift use the same two-sample evidence rule.
  moonroad::CleanupEvidence evidence;
  if (evidence.Record(true, true) || !evidence.BaselineChanged()) return 9;
  if (evidence.Record(false, true) || evidence.BaselineChanged()) return 10;
  if (evidence.Record(true) || !evidence.Record(true) || evidence.BaselineChanged()) return 11;
  evidence.Reset();
  if (evidence.Record(true, true) || !evidence.Record(true) || !evidence.BaselineChanged()) return 12;
  evidence.Reset();
  if (evidence.Record(true) || !evidence.Record(true, true) || !evidence.BaselineChanged()) return 13;
  p.Reset(100);
  if (!p.BeginSample(2100) || p.Record(true, true)) return 14;
  if (!p.BeginSample(4100) || p.Record(false, true) || p.BaselineChanged()) return 15;
  if (!p.BeginSample(6100) || p.Record(true, true)) return 16;
  if (!p.BeginSample(8100) || !p.Record(true, true) || !p.BaselineChanged()) return 17;
  // A known foreign route is still a connection conflict, not a cleanup failure.
  moonroad::NetworkConflictEvidence conflicts;
  if (conflicts.BlocksConnect() || conflicts.BlocksCleanup()) return 18;
  conflicts.RecordOverlap(true);
  if (!conflicts.BlocksConnect() || conflicts.BlocksCleanup()) return 19;
  conflicts.RecordOverlap(false);
  if (!conflicts.BlocksConnect() || !conflicts.BlocksCleanup()) return 20;
  conflicts = {};
  conflicts.branded = true;
  if (!conflicts.BlocksConnect() || !conflicts.BlocksCleanup()) return 21;
  // Exhaustively check ownership and retained-resource combinations.
  for (unsigned mask = 0; mask < 16; ++mask) {
    const bool pinned = (mask & 1) != 0, same = (mask & 2) != 0;
    const bool job = (mask & 4) != 0, baseline = (mask & 8) != 0;
    const bool expected = (pinned && same) || (!pinned && !job && !baseline);
    if (moonroad::MayRetryCleanup(pinned, same, job, baseline) != expected) return 22;
  }
  moonroad::ClientActivityLease activity;
  if (activity.Expired(999999)) return 23;
  activity.Start(100);
  if (activity.Expired(60099) || !activity.Expired(60100)) return 24;
  activity.Observe(50000, false);
  if (!activity.Expired(60100)) return 25;
  activity.Observe(60100, true);
  if (!activity.Expired(60101)) return 26;
  activity.Start(100);
  activity.Observe(3000, true);
  if (activity.Expired(62999) || !activity.Expired(63000)) return 27;
  if (!activity.Expired(2999)) return 28;
  activity.Clear();
  activity.Observe(100, true);
  if (activity.Expired(999999)) return 29;
  activity.Start(500);
  for (std::uint64_t now = 3500; now <= 7200500; now += 3000) {
    if (activity.Expired(now)) return 30;
    activity.Observe(now, true);
  }
  // Every evidence bit is required; a branded or still-present device,
  // active connection, unverified identity or missing GUID must fail closed.
  for (unsigned mask = 0; mask < 128; ++mask) {
    const bool cleanup = mask & 1, verified = mask & 2, same_luid = mask & 4;
    const bool same_guid = mask & 8, branded = mask & 16;
    const bool new_guid_valid = mask & 32, old_device_absent = mask & 64;
    if (moonroad::MayRecognizeReusedLuid(cleanup, verified, same_luid,
        same_guid, branded, new_guid_valid, old_device_absent) != (mask == 103)) return 31;
  }
  // A stale row may be ignored only when ALL eight observations are true.
  // Independent of the absence checks for a completely removed adapter.
  for (unsigned mask = 0; mask < 256; ++mask) {
    if (moonroad::MayAcceptInactiveRow(mask & 1, mask & 2, mask & 4,
        mask & 8, mask & 16, mask & 32, mask & 64, mask & 128) != (mask == 255)) return 37;
  }
  // Two clean samples, interrupted by an unsafe row, must restart the proof.
  evidence.Reset();
  if (evidence.Record(true) || evidence.Record(false) || evidence.Record(true) ||
      !evidence.Record(true)) return 38;
  for (unsigned mask = 0; mask < 256; ++mask) {
    if (moonroad::MayStartAfterRetiredRow(mask & 1, mask & 2, mask & 4,
        mask & 8, mask & 16, mask & 32, mask & 64, mask & 128) != (mask == 255)) return 39;
    if (moonroad::MayRebindFreshInstance(mask & 1, mask & 2, mask & 4,
        mask & 8, mask & 16, mask & 32, mask & 64, mask & 128) != (mask == 255)) return 40;
  }
  if (moonroad::TimingMs(100, 99) != 0 || moonroad::TimingMs(10, 52) != 42 ||
      moonroad::TimingMs(0, 1000000) != 999999 || moonroad::kInteractiveGraceMs >= 1000) return 41;
  if (!moonroad::VirtualWideRouteBlocks(false, true, 1000, true, 1) ||
      !moonroad::VirtualWideRouteBlocks(true, false, 1000, true, 1) ||
      !moonroad::VirtualWideRouteBlocks(true, true, 1000, false, 1) ||
      !moonroad::VirtualWideRouteBlocks(true, true, 1, true, 1) ||
      !moonroad::VirtualWideRouteBlocks(true, true, 0, true, 1) ||
      moonroad::VirtualWideRouteBlocks(true, true, 2, true, 1)) return 42;
  for (const auto* text : {L"happ-xray Happ Tunnel", L"WireGuard", L"Amnezia", L"other TUN adapter"})
    if (!moonroad::KnownVpnInterface(text)) return 43;
  for (const auto* text : {L"Ethernet Intel NIC", L"Radmin VPN Ethernet Adapter", L"tunnelled", L"tun_device"})
    if (moonroad::KnownVpnInterface(text)) return 44;
  for (unsigned mask = 0; mask < 64; ++mask) {
    if (moonroad::IdentityConflictBits(mask & 1, mask & 2, mask & 4,
        mask & 8, mask & 16, mask & 32) != mask) return 45;
  }
  // Renamed row observation is restricted to a previously verified pair.
  // Exhaust every combination including duplicate, rebind and alias match.
  for (unsigned mask = 0; mask < 512; ++mask) {
    const bool expected = (mask & 3) && ((mask & 60) == 60) && !(mask & 448);
    if (moonroad::MayObserveKnownRenamedRow(mask & 1, mask & 2, mask & 4,
        mask & 8, mask & 16, mask & 32, mask & 64, mask & 128, mask & 256)
        != expected) return 46;
  }
  // A known renamed row still requires every cleanup proof. In particular
  // the exact alias is still required by the NEW launch admission policy.
  if (moonroad::MayStartAfterRetiredRow(true, false, true, true, true, true, true, true)) return 47;
  moonroad::RetiredAliasSettle settle;
  if (settle.Expired(0, 34) || settle.Expired(999, 34) || !settle.Expired(1000, 34)) return 48;
  if (settle.Expired(1001, 0) || !settle.Expired(1002, 34) ||
      settle.Expired(2003, 35) || settle.Expired(2004, 2)) return 49;
  moonroad::RetiredAliasSettle flicker;
  if (flicker.Expired(100, 34) || flicker.Expired(900, 0) ||
      flicker.Expired(1099, 34) || !flicker.Expired(1100, 34)) return 50;
  moonroad::RetiredAliasSettle clock;
  if (clock.Expired(100, 34) || !clock.Expired(99, 34)) return 51;
  std::cout << "PASS: renamed verified row observation (512 combinations), admission and bounded settle\n";
  std::cout << "PASS: stability identity diagnostics (64 combinations)\n";
  std::cout << "PASS: NE2 native conflict policy\n";
  std::cout << "PASS: NE2 policy: 512 fresh-launch/rebind combinations and timing\n";
  std::cout << "PASS: recovery policy, baseline drift, conflict isolation, retry ownership, client activity lease, LUID reuse and 256 inactive-row evidence combinations\n";
  return 0;
}
