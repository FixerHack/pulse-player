#ifndef RUNNER_SYSTEM_CHANNEL_H_
#define RUNNER_SYSTEM_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>
#include <vector>

// Ідентифікатор WM_COPYDATA, яким друга копія застосунку передає файли першій.
constexpr ULONG_PTR kOpenFilesCopyData = 0x50554C53;  // 'PULS'

// Канал "pulse/system": глобальні гарячі клавіші (RegisterHotKey)
// та відкриття файлів, переданих іншою копією застосунку.
class SystemChannel {
 public:
  SystemChannel(HWND hwnd, flutter::BinaryMessenger* messenger);
  ~SystemChannel();

  // Повертає true, якщо повідомлення оброблено.
  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam, LRESULT* result);

 private:
  void RegisterHotkeys(bool enable);

  HWND hwnd_;
  bool registered_ = false;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_SYSTEM_CHANNEL_H_
