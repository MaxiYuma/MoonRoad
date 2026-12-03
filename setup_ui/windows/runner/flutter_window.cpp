#include "flutter_window.h"

#include <optional>
#include <variant>

#include "flutter/generated_plugin_registrant.h"

namespace {
// Keep the initiating window above normal windows only during the UAC
// handoff and a short desktop-switch grace period. Never change UAC itself.
constexpr UINT_PTR kElevationRestoreTimer = 0x4D52;
constexpr UINT kElevationRestoreDelayMs = 500;
constexpr UINT kZOrderFlags = SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE;

void ReleaseElevationPin(HWND hwnd) {
  KillTimer(hwnd, kElevationRestoreTimer);
  SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0, kZOrderFlags);
}

bool PinForElevation(HWND hwnd) {
  if (!IsWindow(hwnd)) return false;
  // An immediate retry may still have the temporary pin from the last call.
  if (KillTimer(hwnd, kElevationRestoreTimer)) {
    SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0, kZOrderFlags);
  }
  if (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) return false;
  if (GetForegroundWindow() != hwnd) return false;
  return SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                      kZOrderFlags) != FALSE;
}

void RestoreAfterElevation(HWND hwnd, bool temporary_topmost) {
  if (!IsWindow(hwnd)) return;
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  } else if (!IsWindowVisible(hwnd)) {
    ShowWindow(hwnd, SW_SHOW);
  }
  SetForegroundWindow(hwnd);
  if (temporary_topmost &&
      !SetTimer(hwnd, kElevationRestoreTimer, kElevationRestoreDelayMs,
                nullptr)) {
    ReleaseElevationPin(hwnd);
  }
}
}  // namespace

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
  setup_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "moonroad/setup_window",
      &flutter::StandardMethodCodec::GetInstance());
  setup_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "installedProduct") { result->Success(flutter::EncodableValue(InstallEngine::Installed())); return; }
    if (call.method_name() == "startInstallEngine") {
      const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
      if (!args || !close_blocked_) { result->Error("BAD_ARGUMENT", "Install requires close lock and approved request"); return; }
      const bool temporary_topmost = PinForElevation(GetHandle());
      const auto outcome = install_engine_.Start(GetHandle(), *args);
      RestoreAfterElevation(GetHandle(), temporary_topmost);
      result->Success(flutter::EncodableValue(outcome));
      return;
    }
    if (call.method_name() == "startRemovalEngine") {
      const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
      if (!args || !close_blocked_) { result->Error("BAD_ARGUMENT", "Removal requires close lock"); return; }
      const auto purge=args->find(flutter::EncodableValue("purge")), en=args->find(flutter::EncodableValue("english"));
      if(purge==args->end() || en==args->end() || !std::get_if<bool>(&purge->second) || !std::get_if<bool>(&en->second)){result->Error("BAD_ARGUMENT","Expected booleans");return;}
      const bool temporary_topmost = PinForElevation(GetHandle());
      const auto outcome = install_engine_.StartRemoval(GetHandle(),std::get<bool>(purge->second),std::get<bool>(en->second));
      RestoreAfterElevation(GetHandle(), temporary_topmost);
      result->Success(flutter::EncodableValue(outcome));
      return;
    }
    if (call.method_name() == "closeSetupWindow") {
      if(close_blocked_){result->Error("BUSY","Operation is running");return;}
      result->Success();PostMessageW(GetHandle(),WM_CLOSE,0,0);return;
    }
    if (call.method_name() == "pollInstallEngine") { result->Success(flutter::EncodableValue(install_engine_.Poll())); return; }
    if (call.method_name() == "launchInstalledClient") {
      if (close_blocked_) { result->Error("BUSY", "Installation is running"); return; }
      if (install_engine_.Launch(GetHandle())) {
        result->Success();
        PostMessageW(GetHandle(), WM_CLOSE, 0, 0);
      } else {
        result->Error("LAUNCH_FAILED", "Client launch failed");
      }
      return;
    }
    if (call.method_name() != "setCloseBlocked") { result->NotImplemented(); return; }
    const auto* blocked = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
    if (!blocked) { result->Error("BAD_ARGUMENT", "Expected bool"); return; }
    close_blocked_ = *blocked;
    result->Success();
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
  setup_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_TIMER && wparam == kElevationRestoreTimer) {
    ReleaseElevationPin(hwnd);
    return 0;
  }
  if (close_blocked_ && (message == WM_CLOSE ||
      (message == WM_SYSCOMMAND && (wparam & 0xFFF0) == SC_CLOSE))) return 0;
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
