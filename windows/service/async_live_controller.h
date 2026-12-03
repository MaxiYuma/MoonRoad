// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "session_owner.h"
#include "async_wire.h"
#include <future>
#include <chrono>
#include <string>
#include <memory>
#include <system_error>
namespace moonroad {
// Pipe thread owns admission, receipts and the future. While the future is
// valid ONLY its worker can access LiveController. Never detach a worker.
template<class Controller, class Platform>
class AsyncLiveController {
 public:
  explicit AsyncLiveController(typename Platform::Stop stop) : live_(stop) {}
  void Tick() { Collect(); if (!work_.valid()) live_.Tick(); }
  auto Shutdown() { if (work_.valid()) { work_.wait(); Collect(); } return live_.Shutdown(); }
  std::string Dispatch(const SessionIdentity& id, std::string_view request, std::uint64_t now) {
    if (!id.valid()) return "ERR ACCESS\n";
    Collect();
    std::uint64_t requested_id=0;
    if (IsResultRequest(request, requested_id)) {
      if (!ticket_ || requested_id!=ticket_) return "ERR RESULT\n";
      if (!owner_.same(id)) return "ERR OWNER\n";
      return work_.valid() ? "OK PENDING 1\n" : result_;
    }
    if (work_.valid()) {
      // Conservative transitional state: never claim connected or clean
      // from a snapshot while the operation owns the controller.
      if (request=="STATUS 1\n") return connecting_ ? "OK STATUS 1 CONNECTING\n" : "OK STATUS 1 DISCONNECTING\n";
      if (request=="OWNER 1\n") return initially_free_ ? "OK OWNER 1 FREE\n" : owner_.same(id) ? "OK OWNER 1 SELF\n" : "OK OWNER 1 OTHER\n";
      if (request=="HELLO 1\n") return "OK HELLO 1\n";
      return "ERR BUSY\n";
    }
    const bool connect=IsAsyncProfile(request);
    if (!connect && !IsAsyncDisconnect(request)) return live_.Dispatch(id,request,now);
    const auto owner_reply=live_.Dispatch(id,"OWNER 1\n",now);
    if (!MayQueueOperation(connect,owner_reply)) return "ERR OWNER\n";
    // Revalidate the actual command, owner and token in the existing
    // controller. A queued acknowledgement is NOT an operation success.
    auto bytes=std::make_shared<Scrubbed>();
    bytes->data.assign(request);
    if (connect) bytes->data[8]='1'; // PROFILE 2 -> PROFILE 1
    else bytes->data="DISCONNECT 1\n";
    const auto next=++sequence_;
    if (!next) return "ERR BUSY\n";
    try {
      work_=std::async(std::launch::async,[this,id,bytes] {
        return live_.Dispatch(id,bytes->data,Platform::Now());
      });
    } catch (const std::system_error&) { return "ERR LIVE 8\n"; }
    ticket_=next; owner_=id; connecting_=connect;
    initially_free_=owner_reply=="OK OWNER 1 FREE\n";
    result_.clear();
    return "OK START 1 "+std::to_string(ticket_)+"\n";
  }
 private:
  struct Scrubbed { std::string data; ~Scrubbed(){ if(!data.empty()) Platform::Scrub(data.data(),data.size()); } };
  void Collect() {
    if (work_.valid() && work_.wait_for(std::chrono::milliseconds(0))==std::future_status::ready)
      result_=work_.get();
  }
  Controller live_; // must outlive the worker, including error exits
  SessionIdentity owner_{};
  std::uint64_t sequence_=Platform::Now(), ticket_=0;
  bool connecting_=false, initially_free_=false;
  std::string result_;
  std::future<std::string> work_; // destructor joins before live_ destruction
};
}
