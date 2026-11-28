// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "process_job.h"
#include "pipe_io.h"
#include <string>
#include <string_view>
#include <vector>

namespace novalink {
namespace {
class Attributes final {
 public:
  ~Attributes() { if (list_) DeleteProcThreadAttributeList(list_); }
  DWORD Initialize() {
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 2, 0, &size);
    if (!size) return ERROR_INVALID_DATA;
    buffer_.resize(size);
    auto candidate = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(buffer_.data());
    if (!InitializeProcThreadAttributeList(candidate, 2, 0, &size)) return GetLastError();
    list_ = candidate;
    return ERROR_SUCCESS;
  }
  LPPROC_THREAD_ATTRIBUTE_LIST get() const { return list_; }
 private:
  std::vector<unsigned char> buffer_;
  LPPROC_THREAD_ATTRIBUTE_LIST list_ = nullptr;
};

DWORD ModulePath(std::wstring& result) {
  wchar_t path[32768]{};
  const DWORD count = GetModuleFileNameW(nullptr, path, static_cast<DWORD>(sizeof(path) / sizeof(path[0])));
  if (!count) return GetLastError();
  if (count >= sizeof(path) / sizeof(path[0])) return ERROR_INSUFFICIENT_BUFFER;
  result.assign(path, count);
  return ERROR_SUCCESS;
}
}  // namespace

ProcessJob::~ProcessJob() {
  // The job is non-inheritable. Closing its last handle kills its entire tree.
  if (job_) CloseHandle(job_);
  if (process_) CloseHandle(process_);
#ifdef NOVALINK_SYSTEM_SMOKE
  if (owns_console_) FreeConsole();
#endif
}

DWORD ProcessJob::Start(ProcessMode mode) {
  if (job_ || process_) return ERROR_ALREADY_EXISTS;
  std::wstring executable;
  DWORD error = ModulePath(executable);
  if (error != ERROR_SUCCESS) return error;
  const auto separator = executable.find_last_of(L"\\/");
  if (separator == std::wstring::npos) return ERROR_INVALID_NAME;
  std::wstring directory = executable.substr(0, separator);
#ifdef NOVALINK_SYSTEM_SMOKE
  const std::wstring service_root = directory;
#endif
  std::wstring args;
  std::wstring output_path = L"NUL";
  std::string_view input = kFixtureInput;
  switch (mode) {
#ifdef NOVALINK_PROCESS_FIXTURES
    case ProcessMode::FixtureExit: args = L" --fixture-exit"; break;
    case ProcessMode::FixtureWait: args = L" --fixture-wait"; break;
#endif
    case ProcessMode::XrayConfigTest:
      directory += L"\\core";
      executable = directory + L"\\xray.exe";
      args = L" run -test -config stdin:";
      // No listeners, routes, real profiles, secrets or log files.
      input = R"({"log":{"loglevel":"none"},"inbounds":[],"outbounds":[{"protocol":"freedom","tag":"direct"}]})";
      break;
#ifdef NOVALINK_TUN_SMOKE
    case ProcessMode::XrayTunProbe:
      directory += L"\\core";
      executable = directory + L"\\xray.exe";
      args = L" run -config stdin:";
      // Fixed documentation-only addresses, host routes and TUN DNS. No WFP,
      // real profiles, listeners or outbound network connections.
      output_path = directory + L"\\..\\tun-probe.log";
      input = R"({"log":{"loglevel":"debug"},"inbounds":[{"port":0,"tag":"probe","protocol":"tun","settings":{"name":"NovaLink-WS05c2b23-TUN","mtu":1500,"gateway":["192.0.2.1/30","2001:db8:1::1/64"],"dns":["198.51.100.254","2001:db8:2::254"],"autoSystemRoutingTable":["198.51.100.254/32","2001:db8:2::254/128"],"autoOutboundsInterface":""}}],"outbounds":[{"protocol":"blackhole","tag":"drop"}]})";
      break;
#endif
    default: return ERROR_INVALID_PARAMETER;
  }
  // WS-04a only sends tiny constant payloads before process creation. Larger
  // production configs require a cancellable writer, not this test mechanism.
  if (input.empty() || input.size() > 512) return ERROR_INVALID_DATA;
  SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  HANDLE read_raw = nullptr, write_raw = nullptr;
  if (!CreatePipe(&read_raw, &write_raw, &security, 4096)) return GetLastError();
  Handle reader(read_raw);
  {
    Handle writer(write_raw);
    if (!SetHandleInformation(writer.get(), HANDLE_FLAG_INHERIT, 0)) return GetLastError();
    DWORD written = 0;
    if (!WriteFile(writer.get(), input.data(), static_cast<DWORD>(input.size()), &written, nullptr)) return GetLastError();
    if (written != input.size()) return ERROR_WRITE_FAULT;
  }  // EOF is ready before the child starts.
  // Only the fixed, synthetic TUN probe uses an admin-provisioned log file.
  // No profile or caller input is written here. Never create a file from the service.
  const bool diagnostic = output_path != L"NUL";
  Handle output(CreateFileW(output_path.c_str(),
                           diagnostic ? (GENERIC_WRITE | FILE_READ_ATTRIBUTES) : GENERIC_WRITE,
                           diagnostic ? FILE_SHARE_READ : (FILE_SHARE_READ | FILE_SHARE_WRITE),
                           &security, OPEN_EXISTING,
                           diagnostic ? FILE_FLAG_OPEN_REPARSE_POINT : FILE_ATTRIBUTE_NORMAL, nullptr));
  if (!output.valid()) return GetLastError();
  if (diagnostic) {
    BY_HANDLE_FILE_INFORMATION information{};
    if (GetFileType(output.get()) != FILE_TYPE_DISK ||
        !GetFileInformationByHandle(output.get(), &information) ||
        (information.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)) ||
        information.nNumberOfLinks != 1) return ERROR_ACCESS_DENIED;
    // OPEN_EXISTING begins at offset zero; truncate only after handle validation.
    if (!SetEndOfFile(output.get())) return GetLastError();
  }

  // Use an unnamed non-inheritable job and assign at creation time (Windows 10+).
  HANDLE job = CreateJobObjectW(nullptr, nullptr);
  if (!job) return GetLastError();
  job_ = job;  // destructor covers all following failure paths
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if (!SetInformationJobObject(job_, JobObjectExtendedLimitInformation, &limits,
                               static_cast<DWORD>(sizeof(limits)))) return GetLastError();
  Attributes attributes;
  error = attributes.Initialize();
  if (error != ERROR_SUCCESS) return error;
  HANDLE inherited[] = {reader.get(), output.get()};
  HANDLE jobs[] = {job_};
  if (!UpdateProcThreadAttribute(attributes.get(), 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                 inherited, sizeof(inherited), nullptr, nullptr)) return GetLastError();
  if (!UpdateProcThreadAttribute(attributes.get(), 0, PROC_THREAD_ATTRIBUTE_JOB_LIST,
                                 jobs, sizeof(jobs), nullptr, nullptr)) return GetLastError();
  STARTUPINFOEXW startup{};
  startup.StartupInfo.cb = static_cast<DWORD>(sizeof(startup));
  startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  startup.StartupInfo.hStdInput = reader.get();
  startup.StartupInfo.hStdOutput = output.get();
  startup.StartupInfo.hStdError = output.get();
  startup.lpAttributeList = attributes.get();
  PROCESS_INFORMATION info{};
  std::wstring command = L"\"" + executable + L"\"" + args;
  DWORD flags = CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT;
  LPVOID environment = nullptr;
#ifdef NOVALINK_SYSTEM_SMOKE
  // Build a minimal Unicode environment. Do not inherit PATH, XRAY_LOCATION_*,
  // proxy variables or other service environment overrides.
  wchar_t windows[MAX_PATH]{}, system[MAX_PATH]{};
  const UINT nw = GetSystemWindowsDirectoryW(windows, MAX_PATH);
  const UINT ns = GetSystemDirectoryW(system, MAX_PATH);
  if (!nw || !ns || nw >= MAX_PATH || ns >= MAX_PATH) return ERROR_INVALID_DATA;
  std::wstring block;
  const auto add = [&](const std::wstring& value) { block += value; block += L'\0'; };
  add(std::wstring(L"PATH=") + system);
  add(std::wstring(L"SystemRoot=") + windows);
  add(L"TEMP=" + service_root + L"\\temp");
  add(L"TMP=" + service_root + L"\\temp");
  add(std::wstring(L"WINDIR=") + windows);
  block += L'\0';
  environment = block.data();
  flags |= CREATE_UNICODE_ENVIRONMENT;
  if (mode == ProcessMode::XrayTunProbe) {
    // Only this dedicated session-0 smoke process may allocate a console.
    // Never attach to a pre-existing console or signal an unrelated group.
    if (!AllocConsole()) {
      const DWORD console_error = GetLastError();
      const std::string line = "NovaLink: AllocConsole failed: " +
          std::to_string(console_error) + "\r\n";
      DWORD written = 0;
      WriteFile(output.get(), line.data(), static_cast<DWORD>(line.size()), &written, nullptr);
      return console_error;
    }
    owns_console_ = true;
    flags &= ~static_cast<DWORD>(CREATE_NO_WINDOW);
    flags |= CREATE_NEW_PROCESS_GROUP;
  }
#endif
  if (!CreateProcessW(executable.c_str(), command.data(), nullptr, nullptr, TRUE,
                      flags, environment, directory.c_str(), &startup.StartupInfo, &info)) return GetLastError();
  process_ = info.hProcess;
  CloseHandle(info.hThread);
  return ERROR_SUCCESS;
}

DWORD ProcessJob::Wait(DWORD timeout_ms, DWORD& exit_code) const {
  if (!process_) return ERROR_INVALID_HANDLE;
  const DWORD result = WaitForSingleObject(process_, timeout_ms);
  if (result == WAIT_TIMEOUT) return ERROR_TIMEOUT;
  if (result != WAIT_OBJECT_0) return GetLastError();
  return GetExitCodeProcess(process_, &exit_code) ? ERROR_SUCCESS : GetLastError();
}

#ifdef NOVALINK_SYSTEM_SMOKE
DWORD ProcessJob::RequestGracefulStop(DWORD timeout_ms, DWORD& exit_code) const {
  exit_code = STILL_ACTIVE;
  if (!owns_console_ || !process_ || !job_) return ERROR_INVALID_HANDLE;
  const DWORD child = GetProcessId(process_);
  if (!child || child == GetCurrentProcessId()) return ERROR_INVALID_DATA;
  const DWORD running = Wait(0, exit_code);
  if (running != ERROR_TIMEOUT) return running == ERROR_SUCCESS ? ERROR_PROCESS_ABORTED : running;
  DWORD members[3]{};
  const DWORD count = GetConsoleProcessList(members, 3);
  if (!count) return GetLastError();
  const DWORD self = GetCurrentProcessId();
  if (count != 2 || !((members[0] == child && members[1] == self) ||
                      (members[1] == child && members[0] == self))) return ERROR_INVALID_DATA;
  // CREATE_NEW_PROCESS_GROUP makes the child PID the group ID. CTRL_BREAK
  // targets only that group; never use group 0 (console-wide broadcast).
  if (!GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, child)) return GetLastError();
  return Wait(timeout_ms, exit_code);
}
#endif

DWORD ProcessJob::Stop(DWORD timeout_ms) {
  if (!process_ || !job_) return ERROR_INVALID_HANDLE;
  if (!CloseHandle(job_)) return GetLastError();
  job_ = nullptr;
  DWORD exit_code = 0;
  const DWORD error = Wait(timeout_ms, exit_code);
  if (error != ERROR_SUCCESS) return error;
  CloseHandle(process_);
  process_ = nullptr;
  return ERROR_SUCCESS;
}
}  // namespace novalink
