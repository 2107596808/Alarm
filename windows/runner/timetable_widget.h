#ifndef RUNNER_TIMETABLE_WIDGET_H_
#define RUNNER_TIMETABLE_WIDGET_H_

#include "win32_window.h"

class TimetableWidget : public Win32Window {
 public:
  explicit TimetableWidget(std::function<void()> open);
  bool Open();
  void Update(std::wstring heading, std::wstring focus, std::wstring lessons);

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT message, WPARAM wparam,
                         LPARAM lparam) noexcept override;

 private:
  void Layout(HWND window);
  void Paint(HWND window);

  std::function<void()> open_;
  HWND button_ = nullptr;
  std::wstring heading_;
  std::wstring focus_;
  std::wstring lessons_;
};

#endif
