#include "single_instance.h"

#include "tray_icon.h"

namespace {

// Local\ is one Windows session, so each person signed in to the PC (fast
// user switching, Remote Desktop) has an app of their own. The GUID is the
// installer's AppId (windows/installer/fortiva.iss).
constexpr const wchar_t kMutexName[] =
    L"Local\\FortivaVPN-3056C354-A32A-4525-A7D6-FFA2E7A10C62";

// The window class of win32_window.cpp. Every Flutter app uses it, so the
// window is found by its title too.
constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

// How long a second start waits for the first app's window. That window
// shows itself after Flutter's first frame (flutter_window.cpp), which can
// take some seconds on a slow PC; a click in that time is what starts a
// second copy most often.
constexpr int kTries = 100;
constexpr DWORD kPauseMs = 100;

// Brings the first app's window to the front once it shows. This process
// may do it: Windows lets the program a person has just started take the
// foreground.
//
// A window closed into the tray (flutter_window.cpp) is hidden: that app
// is asked to show it, and this process lets it come to the front.
void ShowRunningWindow(const wchar_t* window_title) {
  for (int i = 0; i < kTries; i++) {
    HWND window = ::FindWindowW(kWindowClassName, window_title);
    if (window && !::IsWindowVisible(window) &&
        ::GetPropW(window, kInTrayProperty)) {
      DWORD process = 0;
      ::GetWindowThreadProcessId(window, &process);
      if (process) {
        ::AllowSetForegroundWindow(process);
      }
      const UINT show = ::RegisterWindowMessageW(kShowWindowMessage);
      if (show) {
        ::PostMessageW(window, show, 0, 0);
      }
      return;
    }
    if (window && ::IsWindowVisible(window)) {
      if (::IsIconic(window)) {
        ::ShowWindow(window, SW_RESTORE);
      }
      ::SetForegroundWindow(window);
      return;
    }
    ::Sleep(kPauseMs);
  }
}

}  // namespace

SingleInstance::~SingleInstance() {
  Release();
}

bool SingleInstance::Claim(const wchar_t* window_title) {
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE, kMutexName);
  const DWORD error = ::GetLastError();
  if (mutex && error != ERROR_ALREADY_EXISTS) {
    // Windows frees the name when the process ends, a crash included.
    mutex_ = mutex;
    return true;
  }
  if (mutex) {
    ::CloseHandle(mutex);
  } else if (error != ERROR_ACCESS_DENIED) {
    // Nothing says another app is open: open a window as before. Access
    // denied means one is, run as administrator.
    return true;
  }
  ShowRunningWindow(window_title);
  return false;
}

void SingleInstance::Release() {
  if (mutex_) {
    ::CloseHandle(mutex_);
    mutex_ = nullptr;
  }
}
