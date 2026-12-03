#include "flutter_window.h"
#include "novalink_tray_panel.h"

#include <optional>
#include <shellapi.h>
#include <flutter/standard_method_codec.h>
#include <cwchar>
#include "resource.h"

namespace {
constexpr UINT kUpdateNoticeId = 0x4d52;
constexpr UINT kUpdateNoticeMessage = WM_APP + 0x2b;
std::wstring NoticeWide(const std::string& text) {
  if (text.empty() || text.size() > 1024 || text.find('\0') != std::string::npos) return {};
  const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), static_cast<int>(text.size()), nullptr, 0);
  if (count <= 0) return {};
  std::wstring out(static_cast<size_t>(count), L'\0');
  if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), static_cast<int>(text.size()), out.data(), count) != count) return {};
  return out;
}
}  // namespace

void FlutterWindow::ClearUpdateNotice() {
  if (!notice_hwnd_) return;
  KillTimer(notice_hwnd_, kUpdateNoticeId);
  if (notice_added_) {
    NOTIFYICONDATAW data{}; data.cbSize = sizeof(data); data.hWnd = notice_hwnd_; data.uID = kUpdateNoticeId;
    Shell_NotifyIconW(NIM_DELETE, &data);
    notice_added_ = false;
  }
}

bool FlutterWindow::ShowUpdateNotice(const std::string& title, const std::string& body) {
  auto wtitle = NoticeWide(title), wbody = NoticeWide(body);
  if (!notice_hwnd_ || wtitle.empty() || wbody.empty()) return false;
  ClearUpdateNotice();
  NOTIFYICONDATAW data{}; data.cbSize = sizeof(data); data.hWnd = notice_hwnd_; data.uID = kUpdateNoticeId;
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  data.uCallbackMessage = kUpdateNoticeMessage;
  data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  if (!data.hIcon) return false;
  wcscpy_s(data.szTip, _countof(data.szTip), L"MoonRoad");
  if (!Shell_NotifyIconW(NIM_ADD, &data)) return false;
  notice_added_ = true;
  data.uFlags = NIF_INFO;
  wcsncpy_s(data.szInfoTitle, _countof(data.szInfoTitle), wtitle.c_str(), _TRUNCATE);
  wcsncpy_s(data.szInfo, _countof(data.szInfo), wbody.c_str(), _TRUNCATE);
  data.dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME;
  if (!SetTimer(notice_hwnd_, kUpdateNoticeId, 60000, nullptr) || !Shell_NotifyIconW(NIM_MODIFY, &data)) {
    ClearUpdateNotice(); return false;
  }
  return true;
}


#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  MoonRoadTrayPanel::Attach(flutter_controller_->engine()->messenger());
  notice_hwnd_ = GetHandle();
  update_notice_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "moonroad/update_notice", &flutter::StandardMethodCodec::GetInstance());
  update_notice_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "cancel") { ClearUpdateNotice(); result->Success(); return; }
    if (call.method_name() != "show") { result->NotImplemented(); return; }
    const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
    if (!args) { result->Success(flutter::EncodableValue(false)); return; }
    auto t = args->find(flutter::EncodableValue("title")); auto b = args->find(flutter::EncodableValue("body"));
    const auto* title = t == args->end() ? nullptr : std::get_if<std::string>(&t->second);
    const auto* body = b == args->end() ? nullptr : std::get_if<std::string>(&b->second);
    result->Success(flutter::EncodableValue(title && body && ShowUpdateNotice(*title, *body)));
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  ClearUpdateNotice();
  notice_hwnd_ = nullptr;
  if (update_notice_) update_notice_->SetMethodCallHandler(nullptr);
  update_notice_.reset();
  MoonRoadTrayPanel::Detach();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kUpdateNoticeMessage && wparam == kUpdateNoticeId) {
    if (lparam == NIN_BALLOONUSERCLICK) {
      ClearUpdateNotice();
      if (update_notice_) update_notice_->InvokeMethod("openUpdates", nullptr);
    } else if (lparam == NIN_BALLOONTIMEOUT) {
      ClearUpdateNotice();
    }
    return 0;
  }
  if (message == WM_TIMER && wparam == kUpdateNoticeId) { ClearUpdateNotice(); return 0; }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
