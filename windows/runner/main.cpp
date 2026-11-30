#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <cerrno>
#include <cwchar>
#include <regex>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {
// This mode runs before Flutter, plugins, the single-instance mutex, or the
// process guard are initialized. Only the existing updater can request it.
// It has the caller's normal token; ShellExecuteEx still requests UAC.
bool ValidToken(const std::wstring& token) {
  return token.size() == 32 && std::all_of(token.begin(), token.end(),
      [](wchar_t c) { return (c >= L'0' && c <= L'9') || (c >= L'a' && c <= L'f'); });
}

struct ScopedHandle {
  HANDLE value;
  explicit ScopedHandle(HANDLE handle) : value(handle) {}
  ~ScopedHandle() { if (value != nullptr) ::CloseHandle(value); }
  ScopedHandle(const ScopedHandle&) = delete;
  ScopedHandle& operator=(const ScopedHandle&) = delete;
};

bool ValidateUpdateParent(DWORD parent_pid, const std::wstring& token,
                          const std::wstring& job_token) {
  const auto job_name = L"Local\\MoonRoad.Guard." + job_token;
  const auto event_name = L"Local\\MoonRoad.Update." + token;
  ScopedHandle parent(::OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION,
                                     FALSE, parent_pid));
  ScopedHandle job(::OpenJobObjectW(JOB_OBJECT_QUERY, FALSE, job_name.c_str()));
  ScopedHandle ready(::OpenEventW(SYNCHRONIZE, FALSE, event_name.c_str()));
  ScopedHandle failed(::OpenEventW(SYNCHRONIZE, FALSE, (event_name + L".Failed").c_str()));
  if (!parent.value || !job.value || !ready.value || !failed.value) return false;
  if (::WaitForSingleObject(parent.value, 0) != WAIT_TIMEOUT ||
      ::WaitForSingleObject(ready.value, 0) != WAIT_TIMEOUT ||
      ::WaitForSingleObject(failed.value, 0) != WAIT_TIMEOUT) return false;
  BOOL parent_in_job = FALSE, helper_in_job = TRUE;
  return ::IsProcessInJob(parent.value, job.value, &parent_in_job) && parent_in_job &&
         ::IsProcessInJob(::GetCurrentProcess(), job.value, &helper_in_job) && !helper_in_job;
  // All query handles are released before asking for elevation.
}

int RunUpdateHelper(int argc, wchar_t** argv) {
  if (argc != 7) return 1;
  const std::wstring path = argv[2], language = argv[3], pid_text = argv[4],
      token = argv[5], job_token = argv[6];
  if ((language != L"ru" && language != L"en") || !ValidToken(token) ||
      !ValidToken(job_token) || pid_text.empty() ||
      !std::all_of(pid_text.begin(), pid_text.end(), [](wchar_t c) { return c >= L'0' && c <= L'9'; })) return 1;
  errno = 0;
  wchar_t* end = nullptr;
  const unsigned long parent_pid = std::wcstoul(pid_text.c_str(), &end, 10);
  if (errno == ERANGE || !end || *end || parent_pid == 0) return 1;
  const auto separator = path.find_last_of(L"\\/");
  if (separator == std::wstring::npos || !std::regex_match(path.substr(separator + 1),
      std::wregex(LR"(MoonRoad-Setup-[0-9]+\.[0-9]+\.[0-9]+-x64\.exe)"))) return 1;
  const DWORD attributes = ::GetFileAttributesW(path.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      (attributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))) return 1;
  if (!ValidateUpdateParent(parent_pid, token, job_token)) return 1;

  const HRESULT hr = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  if (FAILED(hr) && hr != RPC_E_CHANGED_MODE) return 1;
  const std::wstring params = L"/SILENT /NORESTART /NOCLOSEAPPLICATIONS /LANG=" +
      std::wstring(language == L"en" ? L"english" : L"russian") +
      L" /MOONROADUPDATE=1 /MOONROADPID=" + pid_text +
      L" /MOONROADEVENT=" + token + L" /MOONROADJOB=" + job_token;
  wchar_t directory[32768] = {};
  const UINT capacity = static_cast<UINT>(sizeof(directory) / sizeof(directory[0]));
  const UINT length = ::GetSystemDirectoryW(directory, capacity);
  int result = 1;
  if (length > 0 && length < capacity) {
    SHELLEXECUTEINFOW info = {};
    info.cbSize = static_cast<DWORD>(sizeof(info));
    info.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC;
    info.lpVerb = L"runas";
    info.lpFile = path.c_str();
    info.lpParameters = params.c_str();
    info.lpDirectory = directory;
    info.nShow = SW_SHOWNORMAL;
    if (::ShellExecuteExW(&info)) {
      result = 0;
    } else if (::GetLastError() == ERROR_CANCELLED) {
      result = 2;
    }
    if (info.hProcess) ::CloseHandle(info.hProcess);
  }
  if (SUCCEEDED(hr)) ::CoUninitialize();
  return result;
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command)
{
  int helper_argc = 0;
  wchar_t** helper_argv = ::CommandLineToArgvW(::GetCommandLineW(), &helper_argc);
  if (helper_argv) {
    if (helper_argc > 1 && std::wcscmp(helper_argv[1], L"--moonroad-update-helper") == 0) {
      int result = 1;
      try { result = RunUpdateHelper(helper_argc, helper_argv); } catch (...) { result = 1; }
      ::LocalFree(helper_argv);
      return result;
    }
    ::LocalFree(helper_argv);
  }
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent())
  {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(100, 100);
  Win32Window::Size size(440, 720);
  if (!window.Create(L"MoonRoad", origin, size))
  {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0))
  {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
