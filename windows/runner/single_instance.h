#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>

// One Fortiva window per Windows session. Every window drives the one
// tunnel service, so two of them would each run their own connect and
// fight over it.
//
// A second start brings the open window to the front and ends: a shortcut
// clicked again while the first window is still loading, or the tunnel
// service opening the app after an update (windows/core, relaunchAfterUpdate)
// while a copy is still open.
class SingleInstance {
 public:
  SingleInstance() = default;
  ~SingleInstance();

  SingleInstance(const SingleInstance&) = delete;
  SingleInstance& operator=(const SingleInstance&) = delete;

  // True when this is the session's only Fortiva app; it keeps the claim
  // until Release or the end of the process. False when another app holds
  // it: that app's window, titled |window_title|, has been brought to the
  // front, and this process should end without opening one.
  bool Claim(const wchar_t* window_title);

  // Lets the next start open a window. Call it once this app's window is
  // gone, so a start while this process ends is not turned away.
  void Release();

 private:
  HANDLE mutex_ = nullptr;
};

#endif  // RUNNER_SINGLE_INSTANCE_H_
