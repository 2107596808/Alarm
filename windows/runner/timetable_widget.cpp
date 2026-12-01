#include "timetable_widget.h"

#include <utility>

namespace {
constexpr UINT kOpen = 1;
constexpr UINT kPin = 0x210;

int Dp(int value, HWND window) {
  return ::MulDiv(value, ::GetDpiForWindow(window), 96);
}

bool DarkMode() {
  DWORD light = 1;
  DWORD size = sizeof(light);
  ::RegGetValueW(HKEY_CURRENT_USER,
                 L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
  HIGHCONTRASTW contrast{sizeof(contrast), 0, nullptr};
  return light == 0 &&
         (!::SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0) ||
          !(contrast.dwFlags & HCF_HIGHCONTRASTON));
}
}

TimetableWidget::TimetableWidget(std::function<void()> open)
    : open_(std::move(open)) {}

bool TimetableWidget::Open() {
  if (!GetHandle() &&
      !Create(L"\u5b66\u4e60\u53f0 \u00b7 \u684c\u9762\u8bfe\u8868",
              Point(32, 60), Size(360, 370))) {
    Destroy();
    return false;
  }
  ::ShowWindow(GetHandle(), SW_RESTORE);
  ::SetForegroundWindow(GetHandle());
  return true;
}

void TimetableWidget::Update(std::wstring heading, std::wstring focus,
                             std::wstring lessons) {
  heading_ = std::move(heading);
  focus_ = std::move(focus);
  lessons_ = std::move(lessons);
  if (GetHandle()) ::InvalidateRect(GetHandle(), nullptr, FALSE);
}

bool TimetableWidget::OnCreate() {
  const auto window = GetHandle();
  ::SetWindowLongPtrW(window, GWL_EXSTYLE,
                     ::GetWindowLongPtrW(window, GWL_EXSTYLE) | WS_EX_TOOLWINDOW);
  ::SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER);
  ::AppendMenuW(::GetSystemMenu(window, FALSE), MF_STRING, kPin,
                L"\u56fa\u5b9a\u5728\u6700\u524d");
  button_ = ::CreateWindowExW(0, L"BUTTON", L"\u6253\u5f00\u8bfe\u8868",
                             WS_VISIBLE | WS_CHILD | WS_TABSTOP | BS_PUSHBUTTON,
                             0, 0, 0, 0, window,
                             reinterpret_cast<HMENU>(static_cast<UINT_PTR>(kOpen)),
                             ::GetModuleHandleW(nullptr), nullptr);
  if (!button_) return false;
  ::SendMessageW(button_, WM_SETFONT,
                 reinterpret_cast<WPARAM>(::GetStockObject(DEFAULT_GUI_FONT)), TRUE);
  Layout(window);
  return true;
}

void TimetableWidget::OnDestroy() {
  button_ = nullptr;
}

void TimetableWidget::Layout(HWND window) {
  if (!button_) return;
  const auto frame = GetClientArea();
  ::MoveWindow(button_, Dp(16, window), frame.bottom - Dp(42, window),
               Dp(100, window), Dp(28, window), TRUE);
  ::InvalidateRect(window, nullptr, FALSE);
}

void TimetableWidget::Paint(HWND window) {
  PAINTSTRUCT paint{};
  auto dc = ::BeginPaint(window, &paint);
  auto frame = GetClientArea();
  const bool dark = DarkMode();
  auto background = ::CreateSolidBrush(dark ? RGB(24, 45, 40) : ::GetSysColor(COLOR_WINDOW));
  ::FillRect(dc, &frame, background);
  ::DeleteObject(background);
  ::SetBkMode(dc, TRANSPARENT);
  ::SetTextColor(dc, dark ? RGB(229, 246, 239) : ::GetSysColor(COLOR_WINDOWTEXT));
  RECT text = {Dp(16, window), Dp(14, window), frame.right - Dp(16, window),
               frame.bottom - Dp(48, window)};
  const auto draw = [&](const std::wstring& value, int points, int weight) {
    auto font = ::CreateFontW(-Dp(points, window), 0, 0, 0, weight, FALSE,
                              FALSE, FALSE, DEFAULT_CHARSET, 0, 0,
                              CLEARTYPE_QUALITY, 0, L"Microsoft YaHei UI");
    auto previous = ::SelectObject(dc, font ? font : ::GetStockObject(DEFAULT_GUI_FONT));
    constexpr UINT flags = DT_WORDBREAK | DT_NOPREFIX | DT_EDITCONTROL;
    auto bounds = text;
    ::DrawTextW(dc, value.c_str(), -1, &bounds, flags | DT_CALCRECT);
    if (text.top < text.bottom) ::DrawTextW(dc, value.c_str(), -1, &text, flags);
    text.top = bounds.bottom + Dp(12, window);
    ::SelectObject(dc, previous);
    if (font) ::DeleteObject(font);
  };
  draw(heading_, 18, FW_BOLD);
  draw(focus_, 14, FW_SEMIBOLD);
  draw(lessons_, 14, FW_NORMAL);
  ::EndPaint(window, &paint);
}

LRESULT TimetableWidget::MessageHandler(HWND window, UINT message,
                                      WPARAM wparam, LPARAM lparam) noexcept {
  switch (message) {
    case WM_PAINT:
      Paint(window);
      return 0;
    case WM_SIZE:
      Layout(window);
      return 0;
    case WM_SETTINGCHANGE:
    case WM_SYSCOLORCHANGE:
      ::InvalidateRect(window, nullptr, FALSE);
      break;
    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE && button_) ::SetFocus(button_);
      break;
    case WM_COMMAND:
      if (LOWORD(wparam) == kOpen) {
        open_();
        return 0;
      }
      break;
    case WM_SYSCOMMAND:
      if (wparam == kPin) {
        const bool pinned = (::GetWindowLongPtrW(window, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
        ::SetWindowPos(window, pinned ? HWND_NOTOPMOST : HWND_TOPMOST,
                       0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        ::CheckMenuItem(::GetSystemMenu(window, FALSE), kPin, MF_BYCOMMAND |
                         (pinned ? MF_UNCHECKED : MF_CHECKED));
        return 0;
      }
      break;
  }
  return Win32Window::MessageHandler(window, message, wparam, lparam);
}
