// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "recovery_policy.h"
#include <iostream>
int main() {
  novalink::RecoveryPolicy p;
  p.Reset(100);
  if (p.BeginSample(2099) || !p.BeginSample(2100) || p.Record(true)) return 1;
  if (p.BeginSample(2100) || !p.BeginSample(4100) || p.Record(false)) return 2;
  if (!p.BeginSample(6100) || p.Record(true)) return 3;
  if (!p.BeginSample(8100) || !p.Record(true)) return 4;
  p.Reset(8100);
  if (!p.BeginSample(10100) || p.Record(true)) return 5;
  if (p.BeginSample(1) || !p.BeginSample(2001) || p.Record(true)) return 6;
  if (!p.BeginSample(4001) || !p.Record(true)) return 7;
  p.Reset(4001);
  for (std::uint64_t t = 6001; t <= 20001; t += 2000)
    if (!p.BeginSample(t) || p.Record(false)) return 8;
  std::cout << "PASS: recovery policy\n";
  return 0;
}
