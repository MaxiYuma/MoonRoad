// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <cstdint>
#include <string_view>
#include <limits>
namespace moonroad {
inline constexpr std::string_view kAsyncProfile = "PROFILE 2\n";
inline bool IsAsyncProfile(std::string_view s) { return s.substr(0,kAsyncProfile.size()) == kAsyncProfile; }
inline bool IsAsyncDisconnect(std::string_view s) { return s == "DISCONNECT 2\n"; }
inline bool IsResultRequest(std::string_view s, std::uint64_t& id) {
  id = 0;
  constexpr std::string_view prefix = "RESULT 1 ";
  if (s.size() <= prefix.size()+1 || s.substr(0,prefix.size()) != prefix || s.back() != '\n') return false;
  s.remove_prefix(prefix.size()); s.remove_suffix(1);
  if (s.size()>20 || s.front()=='0') return false;
  std::uint64_t value=0;
  for (char c : s) {
    if(c<'0' || c>'9') return false;
    auto d=static_cast<unsigned>(c-'0');
    if(value>(std::numeric_limits<std::uint64_t>::max()-d)/10) return false;
    value=value*10+d;
  }
  id=value; return true;
}
inline bool MayQueueOperation(bool connect, std::string_view owner) {
  return owner=="OK OWNER 1 SELF\n" || (!connect && owner=="OK OWNER 1 FREE\n");
}
}
