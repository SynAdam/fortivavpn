#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "tray_icon.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Answers the app's calls on the runner's own channel.
  void OnWindowCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Tells the app |method| on the runner's channel, with no answer wanted.
  void Tell(const std::string& method);

  // Closes the window into the tray: the app and its tunnel run on.
  void HideToTray();

  // Shows the window again, from the tray or after a second start.
  void ShowFromTray();

  // The icon's click and menu messages (TrayIcon::kMessage).
  void OnTrayMessage(WPARAM wparam, LPARAM lparam);

  // The menu's Quit: the app takes its tunnel down first ("quitAsked"),
  // and the app ends once it answers, or after kQuitWaitMs.
  void AskQuit();

  // Ends the app now: the icon goes, and the close ends the process.
  void EndApp();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // The runner's own channel, "fortiva/window"
  // (lib/services/search_notice.dart).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // Whether the app is searching for a way to connect, with no tunnel up.
  // A close then puts the window on the taskbar, so the search goes on.
  bool searching_ = false;

  // Whether such a close came, and the window was not shown since. The
  // end of the search then ends the app, as the close would have.
  bool closed_while_searching_ = false;

  // The icon in the notification area, from the app's first "tray" call.
  // While it is there, closing the window puts the app in the tray.
  TrayIcon tray_;

  // Whether the window is closed into the tray.
  bool in_tray_ = false;

  // Whether the app is ending: a close then ends it, tray or not. Set by
  // EndApp, and by a sign-out, a shut down or an installer
  // (WM_ENDSESSION).
  bool ending_ = false;

  // Whether Quit asked the app to stop its tunnel and the answer is due.
  bool quit_asked_ = false;

  // Explorer's message when the taskbar starts again, and a second
  // start's message to show this window (kShowWindowMessage).
  UINT taskbar_created_ = 0;
  UINT show_window_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
