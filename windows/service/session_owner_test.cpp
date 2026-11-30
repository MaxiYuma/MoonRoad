// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "session_owner.h"
#include <iostream>

int main() {
  using namespace moonroad;
  SessionIdentity a{};
  a.sid_size = 12;
  a.sid[0] = 1;
  a.sid[1] = 1;
  a.sid[8] = 5;
  a.logon_low = 7;
  a.session = 1;
  auto different_user = a;
  different_user.sid[8] = 6;
  auto different_logon = a;
  different_logon.logon_low = 8;
  auto different_session = a;
  different_session.session = 2;
  auto different_high = a;
  different_high.logon_high = 1;
  SessionOwner owner;
  unsigned passed = 0;
  const auto check = [&](const char* label, const SessionIdentity& id,
                         std::string_view command, std::uint64_t time,
                         std::string_view expected) {
    if (owner.Dispatch(id, command, time) != expected) {
      std::cerr << "FAIL " << label << '\n';
      return false;
    }
    ++passed;
    std::cout << "PASS " << label << '\n';
    return true;
  };
  if (!check("invalid identity", {}, "CLAIM 1\n", 0, "ERR ACCESS\n") ||
      !check("initial free", a, "OWNER 1\n", 0, "OK OWNER 1 FREE\n") ||
      !check("release without claim", a, "RELEASE 1\n", 0, "ERR OWNER\n") ||
      !check("claim", a, "CLAIM 1\n", 1, "OK CLAIM 1\n") ||
      !check("same identity", a, "OWNER 1\n", 2, "OK OWNER 1 SELF\n") ||
      !check("different SID", different_user, "CLAIM 1\n", 3, "ERR OWNER\n") ||
      !check("different logon", different_logon, "RELEASE 1\n", 4, "ERR OWNER\n") ||
      !check("different session", different_session, "CLAIM 1\n", 5, "ERR OWNER\n") ||
      !check("different logon high", different_high, "RELEASE 1\n", 6, "ERR OWNER\n") ||
      !check("other visibility", different_user, "OWNER 1\n", 7, "OK OWNER 1 OTHER\n") ||
      !check("spoof denied", a, "CLAIM 1 S-1-5-18\n", 8, "ERR REQUEST\n") ||
      !check("connect denied", a, "CONNECT 1\n", 9, "ERR REQUEST\n") ||
      !check("disconnect denied", a, "DISCONNECT 1\n", 10, "ERR REQUEST\n") ||
      !check("lease not extended by failed claim", different_user, "CLAIM 1\n", 60000, "ERR OWNER\n") ||
      !check("expiry", different_user, "OWNER 1\n", 60001, "OK OWNER 1 FREE\n") ||
      !check("new owner", different_user, "CLAIM 1\n", 60002, "OK CLAIM 1\n") ||
      !check("former owner denied", a, "RELEASE 1\n", 60003, "ERR OWNER\n") ||
      !check("renew", different_user, "CLAIM 1\n", 60004, "OK CLAIM 1\n") ||
      !check("owner release", different_user, "RELEASE 1\n", 60005, "OK RELEASE 1\n") ||
      !check("free after release", a, "OWNER 1\n", 60006, "OK OWNER 1 FREE\n")) return 1;
  std::cout << "PASS " << passed << " owner policy checks\n";
  return 0;
}
