#include "flutter_window.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <windowsx.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

// How long Quit waits for the app to take its tunnel down and send the
// session's end (DesktopTray.quit) before the app ends anyway.
constexpr UINT kQuitWaitMs = 12000;
constexpr UINT_PTR kQuitTimer = 1;

std::wstring Utf16FromUtf8(const std::string& text) {
  if (text.empty()) {
    return std::wstring();
  }
  const int length = ::MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  if (length <= 0) {
    return std::wstring();
  }
  std::wstring wide(static_cast<size_t>(length), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                        wide.data(), length);
  return wide;
}

const flutter::EncodableValue* Find(const flutter::EncodableMap& map,
                                    const char* key) {
  auto it = map.find(flutter::EncodableValue(std::string(key)));
  return it == map.end() ? nullptr : &it->second;
}

std::wstring TextOf(const flutter::EncodableMap& map, const char* key) {
  const flutter::EncodableValue* value = Find(map, key);
  if (!value) {
    return std::wstring();
  }
  const auto* text = std::get_if<std::string>(value);
  return text ? Utf16FromUtf8(*text) : std::wstring();
}

bool FlagOf(const flutter::EncodableMap& map, const char* key) {
  const flutter::EncodableValue* value = Find(map, key);
  if (!value) {
    return false;
  }
  const auto* flag = std::get_if<bool>(value);
  return flag && *flag;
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
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "fortiva/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        OnWindowCall(call, std::move(result));
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Explorer's restart and a second start must reach this window also when
  // the app runs as administrator.
  taskbar_created_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  show_window_ = ::RegisterWindowMessageW(kShowWindowMessage);
  if (taskbar_created_) {
    ::ChangeWindowMessageFilterEx(GetHandle(), taskbar_created_, MSGFLT_ALLOW,
                                  nullptr);
  }
  if (show_window_) {
    ::ChangeWindowMessageFilterEx(GetHandle(), show_window_, MSGFLT_ALLOW,
                                  nullptr);
  }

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
  tray_.Remove();
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::OnWindowCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() == "searchOn") {
    searching_ = true;
    result->Success();
  } else if (call.method_name() == "searchOff") {
    searching_ = false;
    result->Success();
    // Only while the window is still on the taskbar since such a close.
    const bool end = closed_while_searching_ && ::IsIconic(GetHandle());
    closed_while_searching_ = false;
    if (end) {
      // Posted, so the window and its engine do not go inside this call.
      // A tunnel that is up stays with the service, as after any close.
      ::PostMessage(GetHandle(), WM_CLOSE, 0, 0);
    }
  } else if (call.method_name() == "tray") {
    // TrayState in lib/services/desktop_window.dart. The first call makes
    // the icon, and from then on a close puts the app in the tray.
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args || ending_) {
      result->Success();
      return;
    }
    TrayMenu menu;
    menu.status = TextOf(*args, "status");
    menu.tooltip = TextOf(*args, "tooltip");
    menu.on = FlagOf(*args, "on");
    menu.open = TextOf(*args, "open");
    menu.stop = TextOf(*args, "stop");
    menu.quit = TextOf(*args, "quit");
    menu.rtl = FlagOf(*args, "rtl");
    tray_.Update(GetHandle(), menu);
    result->Success();
  } else if (call.method_name() == "trayGone") {
    // The app ends by itself (its update): a close ends it from now on.
    tray_.Remove();
    ::RemovePropW(GetHandle(), kInTrayProperty);
    result->Success();
  } else if (call.method_name() == "notify") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    const bool posted =
        args && tray_.Notify(TextOf(*args, "title"), TextOf(*args, "body"));
    result->Success(flutter::EncodableValue(posted));
  } else if (call.method_name() == "clearNotice") {
    tray_.ClearNotice();
    result->Success();
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::Tell(const std::string& method) {
  if (window_channel_) {
    window_channel_->InvokeMethod(method, nullptr);
  }
}

void FlutterWindow::HideToTray() {
  ::ShowWindow(GetHandle(), SW_HIDE);
  in_tray_ = true;
  ::SetPropW(GetHandle(), kInTrayProperty, reinterpret_cast<HANDLE>(1));
  Tell("windowHidden");
}

void FlutterWindow::ShowFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
  if (!::IsWindowVisible(hwnd)) {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  }
  ::SetForegroundWindow(hwnd);
  ::RemovePropW(hwnd, kInTrayProperty);
  if (in_tray_) {
    in_tray_ = false;
    Tell("windowShown");
  }
}

void FlutterWindow::OnTrayMessage(WPARAM wparam, LPARAM lparam) {
  switch (LOWORD(lparam)) {
    case NIN_SELECT:
    case NIN_KEYSELECT:
      ShowFromTray();
      break;
    case NIN_BALLOONUSERCLICK:
      ShowFromTray();
      Tell("noticeOpened");
      break;
    case WM_CONTEXTMENU:
      switch (tray_.ShowMenu(GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam))) {
        case TrayIcon::kOpen:
          ShowFromTray();
          break;
        case TrayIcon::kStop:
          Tell("trayStop");
          break;
        case TrayIcon::kQuit:
          AskQuit();
          break;
      }
      break;
  }
}

void FlutterWindow::AskQuit() {
  if (quit_asked_ || ending_) {
    return;
  }
  quit_asked_ = true;
  ::SetTimer(GetHandle(), kQuitTimer, kQuitWaitMs, nullptr);
  if (!window_channel_) {
    EndApp();
    return;
  }
  // Any answer ends the app: done, an error, or nothing in Dart to ask.
  window_channel_->InvokeMethod(
      "quitAsked", nullptr,
      std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
          [this](const flutter::EncodableValue*) { EndApp(); },
          [this](const std::string&, const std::string&,
                 const flutter::EncodableValue*) { EndApp(); },
          [this]() { EndApp(); }));
}

void FlutterWindow::EndApp() {
  HWND hwnd = GetHandle();
  if (ending_ || !hwnd) {
    return;
  }
  ending_ = true;
  ::KillTimer(hwnd, kQuitTimer);
  tray_.Remove();
  ::RemovePropW(hwnd, kInTrayProperty);
  // Posted, so the window and its engine do not go inside a call.
  ::PostMessage(hwnd, WM_CLOSE, 0, 0);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == show_window_ && show_window_ != 0) {
    // A second start of the app asks for this window (single_instance.cpp).
    ShowFromTray();
    return 0;
  }
  if (message == taskbar_created_ && taskbar_created_ != 0) {
    tray_.Readd();
  }

  switch (message) {
    case TrayIcon::kMessage:
      OnTrayMessage(wparam, lparam);
      return 0;
    case WM_TIMER:
      if (wparam == kQuitTimer) {
        // The app did not answer Quit in time: it ends anyway.
        EndApp();
        return 0;
      }
      break;
    case WM_CLOSE:
      // With the icon there, closing the window puts the app in the tray,
      // and the tunnel and the app's watch of it go on (clients #583). The
      // icon's menu, a click on it or a second start shows it again.
      if (!ending_ && tray_.added()) {
        HideToTray();
        return 0;
      }
      // While the app searches, closing the window puts it on the taskbar
      // and the search goes on. A second start shows it again
      // (single_instance.cpp).
      if (!ending_ && searching_) {
        ::ShowWindow(hwnd, SW_MINIMIZE);
        closed_while_searching_ = true;
        return 0;
      }
      break;
    case WM_SIZE:
      // Shown again: the end of the search no longer ends the app.
      if (wparam != SIZE_MINIMIZED) {
        closed_while_searching_ = false;
      }
      break;
    case WM_ENDSESSION:
      // Windows is signing out, or an installer asks the app to close
      // (Restart Manager): the close that follows ends the app, as before,
      // and the tunnel stays with the service.
      if (wparam) {
        searching_ = false;
        ending_ = true;
        tray_.Remove();
      }
      break;
  }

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
