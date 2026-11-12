#ifndef RUNNER_SMTC_H_
#define RUNNER_SMTC_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>

// Повідомлення, яким кнопки SMTC (вони приходять з фонового потоку)
// передаються у головний потік вікна. WPARAM — індекс кнопки.
constexpr UINT kSmtcButtonMessage = WM_APP + 0x51;

// System Media Transport Controls: панель Windows з поточним треком
// і апаратні медіа-клавіші. Канал: "pulse/smtc".
class Smtc {
 public:
  Smtc(HWND hwnd, flutter::BinaryMessenger* messenger);
  ~Smtc();

  // Викликається з MessageHandler вікна на kSmtcButtonMessage.
  void DispatchButton(WPARAM button);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_SMTC_H_
