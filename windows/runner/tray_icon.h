#ifndef RUNNER_TRAY_ICON_H_
#define RUNNER_TRAY_ICON_H_

#include <windows.h>

#include <string>

// The window property that says the window is closed into the tray. A
// second start of the app (single_instance.cpp) then asks this one to show
// its window with the message named kShowWindowMessage.
constexpr const wchar_t kInTrayProperty[] = L"FortivaVPN.InTray";
constexpr const wchar_t kShowWindowMessage[] = L"FortivaVPN.ShowWindow";

// What the icon and its menu show, as the app sends it (TrayState in
// lib/services/desktop_window.dart). The texts are in the app's language.
struct TrayMenu {
  std::wstring status;
  std::wstring tooltip;
  bool on = false;
  std::wstring open;
  // Empty: no stop line, because nothing is up or on its way.
  std::wstring stop;
  std::wstring quit;
  // The app's language is written right to left.
  bool rtl = false;
};

// The app's icon in the notification area, while the app runs with its
// window closed (clients #583). Its window gets kMessage for the clicks on
// it and on its notices (NOTIFYICON_VERSION_4).
class TrayIcon {
 public:
  static constexpr UINT kMessage = WM_APP + 1;

  // The menu's commands, as ShowMenu returns them.
  static constexpr UINT kOpen = 1;
  static constexpr UINT kStop = 2;
  static constexpr UINT kQuit = 3;

  TrayIcon() = default;
  ~TrayIcon();

  TrayIcon(const TrayIcon&) = delete;
  TrayIcon& operator=(const TrayIcon&) = delete;

  // Shows |menu| on |window|'s icon, and adds the icon the first time.
  // False when the notification area did not take it, for example with no
  // taskbar running: the caller then lets a close end the app.
  bool Update(HWND window, const TrayMenu& menu);

  // Adds the icon again, for the TaskbarCreated message: Explorer started
  // again and forgot every icon.
  void Readd();

  // Takes the icon away. A later Update adds it again.
  void Remove();

  bool added() const { return added_; }

  // A notice next to the icon, which Windows 10 and 11 show as a
  // notification. False when there is no icon.
  bool Notify(const std::wstring& title, const std::wstring& body);

  // Takes away the notice Notify showed, if it still shows.
  void ClearNotice();

  // Shows the menu at |x|, |y| and returns the command picked, or 0.
  UINT ShowMenu(int x, int y);

 private:
  bool Add();
  HICON IconNow();

  HWND window_ = nullptr;
  bool added_ = false;
  TrayMenu menu_;
  HICON on_icon_ = nullptr;
  HICON off_icon_ = nullptr;
  HICON notice_icon_ = nullptr;
};

#endif  // RUNNER_TRAY_ICON_H_
