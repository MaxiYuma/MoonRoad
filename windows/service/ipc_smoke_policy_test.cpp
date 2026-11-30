// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "ipc_smoke_policy.h"
#include <iostream>

int main() {
  using namespace moonroad;
  SessionIdentity a{};
  a.sid_size = 12; a.sid[0] = 1; a.sid[1] = 1; a.sid[8] = 5;
  a.logon_low = 7; a.session = 1;
  auto other = a; other.logon_low = 8;
  auto different_user = a; different_user.sid[8] = 6;
  SessionOwner owner;
  unsigned n = 0;
  const auto check = [&](const SessionIdentity& id, std::string_view cmd,
      std::uint64_t now, std::string_view expected) {
    const auto actual = DispatchSmoke(owner, id, cmd, now);
    if (actual != expected) { std::cerr << "FAIL " << cmd << "got " << actual; return false; }
    ++n; return true;
  };
  if (!check({}, "VALIDATE 1 TLS\n", 0, "ERR ACCESS\n") ||
      !check(a, "VALIDATE 1 TLS\n", 0, "ERR OWNER\n") ||
      !check(a, "CLAIM 1\n", 1, "OK CLAIM 1\n") ||
      !check(a, "VALIDATE 1 TLS\n", 2, "OK VALIDATE 1\n") ||
      !check(a, "VALIDATE 1 BAD\n", 3, "ERR CONFIG\n") ||
      !check(other, "VALIDATE 1 TLS\n", 4, "ERR OWNER\n") ||
      !check(different_user, "VALIDATE 1 TLS\n", 5, "ERR OWNER\n") ||
      !check(a, "VALIDATE 1 TLS arbitrary\n", 6, "ERR REQUEST\n") ||
      !check(a, "CONNECT 1\n", 7, "ERR REQUEST\n") ||
      !check(a, "DISCONNECT 1\n", 8, "ERR REQUEST\n") ||
      !check(a, "VALIDATE 1 TLS\n", 60000, "OK VALIDATE 1\n") ||
      !check(a, "VALIDATE 1 TLS\n", 60001, "ERR OWNER\n") ||
      !check(a, "CLAIM 1\n", 60002, "OK CLAIM 1\n") ||
      !check(a, "RELEASE 1\n", 60003, "OK RELEASE 1\n") ||
      !check(a, "VALIDATE 1 TLS\n", 60004, "ERR OWNER\n")) return 1;
  std::cout << "PASS IPC policy: " << n << " checks\n";
}
