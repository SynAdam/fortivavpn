#include "tray_icon.h"

#include <shellapi.h>

#include <cstdint>
#include <iterator>
#include <vector>

#include "resource.h"

namespace {

constexpr UINT kIconId = 1;

// The app's icon at |width| by |height|. Shared, so it is never destroyed.
HICON LoadAppIcon(int width, int height) {
  return static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      width, height, LR_DEFAULTCOLOR | LR_SHARED));
}

// A grey copy of |icon|, shown while no tunnel carries. Null when Windows
// cannot make one: the coloured icon is shown then.
HICON GreyCopy(HICON icon) {
  ICONINFO info{};
  if (!icon || !::GetIconInfo(icon, &info)) {
    return nullptr;
  }
  HICON grey = nullptr;
  BITMAP bitmap{};
  if (info.hbmColor &&
      ::GetObjectW(info.hbmColor, sizeof(bitmap), &bitmap) &&
      bitmap.bmWidth > 0 && bitmap.bmHeight > 0) {
    BITMAPINFO header{};
    header.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    header.bmiHeader.biWidth = bitmap.bmWidth;
    header.bmiHeader.biHeight = -bitmap.bmHeight;  // top row first
    header.bmiHeader.biPlanes = 1;
    header.bmiHeader.biBitCount = 32;
    header.bmiHeader.biCompression = BI_RGB;
    std::vector<uint32_t> pixels(static_cast<size_t>(bitmap.bmWidth) *
                                 static_cast<size_t>(bitmap.bmHeight));
    HDC screen = ::GetDC(nullptr);
    if (screen &&
        ::GetDIBits(screen, info.hbmColor, 0, bitmap.bmHeight, pixels.data(),
                    &header, DIB_RGB_COLORS) == bitmap.bmHeight) {
      for (uint32_t& pixel : pixels) {
        const uint32_t alpha = pixel & 0xFF000000u;
        const uint32_t red = (pixel >> 16) & 0xFFu;
        const uint32_t green = (pixel >> 8) & 0xFFu;
        const uint32_t blue = pixel & 0xFFu;
        const uint32_t luma = (red * 30 + green * 59 + blue * 11) / 100;
        pixel = alpha | (luma << 16) | (luma << 8) | luma;
      }
      if (::SetDIBits(screen, info.hbmColor, 0, bitmap.bmHeight,
                      pixels.data(), &header,
                      DIB_RGB_COLORS) == bitmap.bmHeight) {
        grey = ::CreateIconIndirect(&info);
      }
    }
    if (screen) {
      ::ReleaseDC(nullptr, screen);
    }
  }
  if (info.hbmColor) {
    ::DeleteObject(info.hbmColor);
  }
  if (info.hbmMask) {
    ::DeleteObject(info.hbmMask);
  }
  return grey;
}

// Copies |text| into a fixed field of NOTIFYICONDATAW, cut to fit.
template <size_t N>
void CopyInto(wchar_t (&field)[N], const std::wstring& text) {
  ::wcsncpy_s(field, N, text.c_str(), _TRUNCATE);
}

NOTIFYICONDATAW DataFor(HWND window, UINT flags) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kIconId;
  data.uFlags = flags;
  return data;
}

}  // namespace

TrayIcon::~TrayIcon() {
  Remove();
  if (off_icon_) {
    ::DestroyIcon(off_icon_);
    off_icon_ = nullptr;
  }
}

HICON TrayIcon::IconNow() {
  if (!on_icon_) {
    on_icon_ = LoadAppIcon(::GetSystemMetrics(SM_CXSMICON),
                           ::GetSystemMetrics(SM_CYSMICON));
    off_icon_ = GreyCopy(on_icon_);
  }
  if (!menu_.on && off_icon_) {
    return off_icon_;
  }
  return on_icon_;
}

bool TrayIcon::Add() {
  NOTIFYICONDATAW data =
      DataFor(window_, NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP);
  data.uCallbackMessage = kMessage;
  data.hIcon = IconNow();
  CopyInto(data.szTip, menu_.tooltip);
  if (!::Shell_NotifyIconW(NIM_ADD, &data)) {
    return false;
  }
  data.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &data);
  added_ = true;
  return true;
}

bool TrayIcon::Update(HWND window, const TrayMenu& menu) {
  window_ = window;
  menu_ = menu;
  if (!added_) {
    return Add();
  }
  NOTIFYICONDATAW data = DataFor(window_, NIF_ICON | NIF_TIP | NIF_SHOWTIP);
  data.hIcon = IconNow();
  CopyInto(data.szTip, menu_.tooltip);
  if (!::Shell_NotifyIconW(NIM_MODIFY, &data)) {
    // Explorer lost it without a TaskbarCreated message: add it again.
    added_ = false;
    return Add();
  }
  return true;
}

void TrayIcon::Readd() {
  if (!added_ || !window_) {
    return;
  }
  added_ = false;
  Add();
}

void TrayIcon::Remove() {
  if (!added_) {
    return;
  }
  NOTIFYICONDATAW data = DataFor(window_, 0);
  ::Shell_NotifyIconW(NIM_DELETE, &data);
  added_ = false;
}

bool TrayIcon::Notify(const std::wstring& title, const std::wstring& body) {
  if (!added_) {
    return false;
  }
  if (!notice_icon_) {
    notice_icon_ = LoadAppIcon(::GetSystemMetrics(SM_CXICON),
                               ::GetSystemMetrics(SM_CYICON));
  }
  NOTIFYICONDATAW data = DataFor(window_, NIF_INFO);
  CopyInto(data.szInfoTitle, title);
  CopyInto(data.szInfo, body);
  data.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON;
  data.hBalloonIcon = notice_icon_;
  if (!notice_icon_) {
    data.dwInfoFlags = NIIF_INFO;
  }
  return ::Shell_NotifyIconW(NIM_MODIFY, &data) != FALSE;
}

void TrayIcon::ClearNotice() {
  if (!added_) {
    return;
  }
  // An empty text takes the notice away.
  NOTIFYICONDATAW data = DataFor(window_, NIF_INFO);
  ::Shell_NotifyIconW(NIM_MODIFY, &data);
}

UINT TrayIcon::ShowMenu(int x, int y) {
  HMENU menu = ::CreatePopupMenu();
  if (!menu) {
    return 0;
  }
  ::AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, menu_.status.c_str());
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kOpen, menu_.open.c_str());
  if (!menu_.stop.empty()) {
    ::AppendMenuW(menu, MF_STRING, kStop, menu_.stop.c_str());
  }
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kQuit, menu_.quit.c_str());
  ::SetMenuDefaultItem(menu, kOpen, FALSE);

  // Only a menu whose window is in front closes when the person clicks
  // somewhere else.
  ::SetForegroundWindow(window_);
  UINT flags = TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON;
  flags |= ::GetSystemMetrics(SM_MENUDROPALIGNMENT) ? TPM_RIGHTALIGN
                                                     : TPM_LEFTALIGN;
  if (menu_.rtl) {
    flags |= TPM_LAYOUTRTL;
  }
  const UINT picked = static_cast<UINT>(
      ::TrackPopupMenuEx(menu, flags, x, y, window_, nullptr));
  ::PostMessageW(window_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  return picked;
}
