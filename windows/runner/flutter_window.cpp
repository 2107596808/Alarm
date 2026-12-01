#include "flutter_window.h"

#include <optional>
#include <shellapi.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"

namespace {
constexpr UINT kTrayMessage = WM_APP + 47;
constexpr UINT kTrayId = 1;
constexpr UINT kTrayOpen = 1;
constexpr UINT kTrayQuit = 2;
const UINT kTaskbarCreated = ::RegisterWindowMessageW(L"TaskbarCreated");

std::wstring WideText(const std::string& text) {
  const int length = ::MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, nullptr, 0);
  if (length <= 0 || length > 8192) return {};
  std::wstring wide(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, wide.data(), length);
  wide.pop_back();
  return wide;
}

std::wstring WidgetText(const flutter::EncodableMap& map, const char* key) {
  const auto entry = map.find(flutter::EncodableValue(key));
  if (entry == map.end()) return {};
  const auto* text = std::get_if<std::string>(&entry->second);
  return text ? WideText(*text) : std::wstring{};
}
}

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
  question_media_ = std::make_unique<QuestionMediaJobs>(
      GetHandle(), flutter_controller_->engine()->messenger());
  flutter::MethodChannel<flutter::EncodableValue> update_channel(
      flutter_controller_->engine()->messenger(), "study_alarm/update",
      &flutter::StandardMethodCodec::GetInstance());
  update_channel.SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "version") {
      result->NotImplemented();
      return;
    }
    result->Success(flutter::EncodableValue(flutter::EncodableMap{
        {flutter::EncodableValue("name"), flutter::EncodableValue(FLUTTER_VERSION)},
        {flutter::EncodableValue("arch"), flutter::EncodableValue("x86_64")},
    }));
  });
  reminders_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "study_alarm/reminders",
      &flutter::StandardMethodCodec::GetInstance());
  timetable_widget_ = std::make_unique<TimetableWidget>([this] {
    RestoreFromTray();
    reminders_channel_->InvokeMethod("openTimetable", nullptr);
  });
  reminders_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "tray") {
      if (ShowTray()) {
        ::ShowWindow(GetHandle(), SW_HIDE);
        result->Success();
      } else {
        result->Error("TRAY", "Could not create the tray shortcut");
      }
      return;
    }
    if (call.method_name() == "showWidget") {
      if (timetable_widget_->Open()) result->Success();
      else result->Error("WIDGET", "Could not open the timetable widget");
      return;
    }
    const auto* args = call.arguments() == nullptr ? nullptr :
        std::get_if<flutter::EncodableMap>(call.arguments());
    if (call.method_name() == "widgetData" && args != nullptr) {
      timetable_widget_->Update(WidgetText(*args, "heading"),
                                WidgetText(*args, "focus"),
                                WidgetText(*args, "lessons"));
      result->Success();
      return;
    }
    if (call.method_name() != "notify" || args == nullptr) {
      result->NotImplemented();
      return;
    }
    if (!ShowTray()) {
      result->Error("TRAY", "Could not create the tray shortcut");
      return;
    }
    NOTIFYICONDATAW icon{};
    icon.cbSize = sizeof(icon);
    icon.hWnd = GetHandle();
    icon.uID = kTrayId;
    icon.uFlags = NIF_INFO;
    icon.dwInfoFlags = NIIF_INFO;
    ::lstrcpynW(icon.szInfoTitle, L"\u5B66\u4E60\u53F0", ARRAYSIZE(icon.szInfoTitle));
    const auto text = WidgetText(*args, "text");
    ::lstrcpynW(icon.szInfo, text.c_str(), ARRAYSIZE(icon.szInfo));
    if (::Shell_NotifyIconW(NIM_MODIFY, &icon)) {
      const auto course = args->find(flutter::EncodableValue("course"));
      reminder_opens_timetable_ =
          course != args->end() && std::get_if<bool>(&course->second) &&
          std::get<bool>(course->second);
      result->Success();
    } else {
      result->Error("TRAY", "Could not show the reminder");
    }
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

bool FlutterWindow::ShowTray() {
  if (tray_visible_) return true;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = GetHandle();
  icon.uID = kTrayId;
  icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  icon.uCallbackMessage = kTrayMessage;
  icon.hIcon = ::LoadIconW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  ::lstrcpynW(icon.szTip, L"\u5B66\u4E60\u53F0", ARRAYSIZE(icon.szTip));
  tray_visible_ = ::Shell_NotifyIconW(NIM_ADD, &icon) != FALSE;
  return tray_visible_;
}

void FlutterWindow::RestoreFromTray() {
  ::ShowWindow(GetHandle(), SW_RESTORE);
  ::SetForegroundWindow(GetHandle());
}

void FlutterWindow::OnDestroy() {
  if (timetable_widget_) timetable_widget_->Destroy();
  timetable_widget_.reset();
  reminders_channel_.reset();
  if (tray_visible_) {
    NOTIFYICONDATAW icon{};
    icon.cbSize = sizeof(icon);
    icon.hWnd = GetHandle();
    icon.uID = kTrayId;
    ::Shell_NotifyIconW(NIM_DELETE, &icon);
    tray_visible_ = false;
  }
  question_media_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (kTaskbarCreated != 0 && message == kTaskbarCreated && tray_visible_) {
    tray_visible_ = false;
    if (!ShowTray()) RestoreFromTray();
  }
  if (message == kTrayMessage) {
    if (lparam == WM_LBUTTONDBLCLK || lparam == NIN_BALLOONUSERCLICK) {
      RestoreFromTray();
      if (lparam == NIN_BALLOONUSERCLICK && reminder_opens_timetable_ &&
          reminders_channel_) {
        reminders_channel_->InvokeMethod("openTimetable", nullptr);
      }
    } else if (lparam == WM_RBUTTONUP) {
      HMENU menu = ::CreatePopupMenu();
      if (menu != nullptr) {
        ::AppendMenuW(menu, MF_STRING, kTrayOpen, L"\u6253\u5F00\u5B66\u4E60\u53F0");
        ::AppendMenuW(menu, MF_STRING, kTrayQuit, L"\u9000\u51FA");
        POINT cursor{};
        ::GetCursorPos(&cursor);
        ::SetForegroundWindow(hwnd);
        const UINT action = ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY,
            cursor.x, cursor.y, 0, hwnd, nullptr);
        ::DestroyMenu(menu);
        if (action == kTrayOpen) RestoreFromTray();
        if (action == kTrayQuit) ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
      }
    }
    return 0;
  }
  if (message == QuestionMediaJobs::kDecoded && question_media_) {
    question_media_->Complete();
    return 0;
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
