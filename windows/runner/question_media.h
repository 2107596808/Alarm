#ifndef RUNNER_QUESTION_MEDIA_H_
#define RUNNER_QUESTION_MEDIA_H_

#include <windows.h>

#include <flutter/binary_messenger.h>

#include <memory>

class QuestionMediaJobs {
 public:
  static constexpr UINT kDecoded = WM_APP + 43;

  QuestionMediaJobs(HWND window, flutter::BinaryMessenger* messenger);
  ~QuestionMediaJobs();
  void Complete();

 private:
  struct State;
  std::shared_ptr<State> state_;
};

#endif
