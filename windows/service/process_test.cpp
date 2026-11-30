// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "process_job.h"
#include "pipe_io.h"
#include <iostream>
#include <string>
#include <string_view>

namespace {
using moonroad::ProcessJob;
using moonroad::ProcessMode;

int Fail(const char* step, DWORD error) {
  std::cerr << "FAIL " << step << ": " << error << '\n';
  return 1;
}

// Refuse elevation, including LocalSystem; this executable is for development only.
bool IsUnelevated() {
  HANDLE raw = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &raw)) return false;
  moonroad::Handle token(raw);
  TOKEN_ELEVATION elevation{};
  DWORD bytes = 0;
  DWORD session = 0;
  return GetTokenInformation(token.get(), TokenElevation, &elevation, sizeof(elevation), &bytes) &&
         !elevation.TokenIsElevated &&
         GetTokenInformation(token.get(), TokenSessionId, &session, sizeof(session), &bytes) && session != 0;
}

int Fixture(bool hold) {
  std::string received;
  char buffer[128]{};
  DWORD count = 0;
  for (;;) {
    if (!ReadFile(GetStdHandle(STD_INPUT_HANDLE), buffer, sizeof(buffer), &count, nullptr)) {
      if (GetLastError() == ERROR_BROKEN_PIPE) break;
      return 3;
    }
    if (!count) break;
    received.append(buffer, count);
    if (received.size() > 512) return 4;
  }
  if (received != moonroad::kFixtureInput) return 5;
  if (hold) Sleep(INFINITE);
  return 0;
}

int RunTest(bool xray) {
  DWORD code = 0;
  {
    ProcessJob child;
    DWORD error = child.Start(ProcessMode::FixtureExit);
    if (error) return Fail("fixture start", error);
    error = child.Wait(5000, code);
    if (error) return Fail("fixture wait", error);
    if (code) return Fail("fixture exit code", code);
    std::cout << "PASS stdin and natural exit\n";
  }
  {
    ProcessJob child;
    DWORD error = child.Start(ProcessMode::FixtureWait);
    if (error) return Fail("hold start", error);
    error = child.Start(ProcessMode::FixtureExit);
    if (error != ERROR_ALREADY_EXISTS) return Fail("duplicate start", error);
    std::cout << "PASS duplicate start rejected\n";
    error = child.Wait(300, code);
    if (error != ERROR_TIMEOUT) return Fail("expected wait timeout", error);
    std::cout << "PASS wait timeout\n";
    error = child.Stop(5000);
    if (error) return Fail("job close and process exit", error);
    std::cout << "PASS job close and process exit\n";
    error = child.Start(ProcessMode::FixtureExit);
    if (error) return Fail("restart", error);
    error = child.Wait(5000, code);
    if (error) return Fail("restart wait", error);
    if (code) return Fail("restart exit code", code);
    std::cout << "PASS restart after stop\n";
  }
  if (xray) {
    ProcessJob child;
    DWORD error = child.Start(ProcessMode::XrayConfigTest);
    if (error) return Fail("Xray config-test start", error);
    error = child.Wait(15000, code);
    if (error) return Fail("Xray config-test wait", error);
    if (code) return Fail("Xray config-test exit code", code);
    std::cout << "PASS Xray config test via stdin (no tunnel)\n";
  }
  return 0;
}
}  // namespace

int main(int argc, char** argv) {
  if (!IsUnelevated()) return Fail("run in a non-elevated interactive terminal", ERROR_ACCESS_DENIED);
  const std::string_view mode = argc == 2 ? argv[1] : "";
  if (mode == "--fixture-exit") return Fixture(false);
  if (mode == "--fixture-wait") return Fixture(true);
  if (mode == "fixture") return RunTest(false);
  if (mode == "xray") return RunTest(true);
  std::cerr << "Usage: MoonRoad.Service.ProcessTest fixture|xray\n";
  return 2;
}
