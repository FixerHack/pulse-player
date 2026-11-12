#include "system_channel.h"

#include <flutter/standard_method_codec.h>

using flutter::EncodableList;
using flutter::EncodableValue;

namespace {

struct Hotkey {
  int id;
  UINT mods;
  UINT vk;
  const char* name;
};

// Ctrl+Alt+… — рідко зайняті іншими програмами.
const Hotkey kHotkeys[] = {
    {1, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, VK_SPACE, "toggle"},
    {2, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, VK_RIGHT, "next"},
    {3, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, VK_LEFT, "previous"},
    {4, MOD_CONTROL | MOD_ALT, VK_UP, "volumeUp"},
    {5, MOD_CONTROL | MOD_ALT, VK_DOWN, "volumeDown"},
    {6, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'L', "like"},
    {7, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'P', "show"},
};

}  // namespace

SystemChannel::SystemChannel(HWND hwnd, flutter::BinaryMessenger* messenger) : hwnd_(hwnd) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "pulse/system", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "setHotkeys") {
      const auto* enable = std::get_if<bool>(call.arguments());
      RegisterHotkeys(enable && *enable);
      // Повертаємо, скільки комбінацій вдалося зареєструвати (інші могли бути зайняті).
      result->Success(EncodableValue(registered_));
    } else {
      result->NotImplemented();
    }
  });
}

SystemChannel::~SystemChannel() { RegisterHotkeys(false); }

void SystemChannel::RegisterHotkeys(bool enable) {
  for (const auto& h : kHotkeys) UnregisterHotKey(hwnd_, h.id);
  registered_ = false;
  if (!enable) return;
  for (const auto& h : kHotkeys) {
    if (RegisterHotKey(hwnd_, h.id, h.mods, h.vk)) registered_ = true;
  }
}

bool SystemChannel::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam, LRESULT* result) {
  if (message == WM_HOTKEY) {
    for (const auto& h : kHotkeys) {
      if (h.id == static_cast<int>(wparam)) {
        channel_->InvokeMethod("hotkey", std::make_unique<EncodableValue>(h.name));
        *result = 0;
        return true;
      }
    }
  } else if (message == WM_COPYDATA) {
    const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
    if (cds && cds->dwData == kOpenFilesCopyData && cds->lpData) {
      // Шляхи у UTF-8, розділені '\n'.
      std::string data(static_cast<const char*>(cds->lpData), cds->cbData);
      EncodableList files;
      size_t start = 0;
      while (start <= data.size()) {
        size_t end = data.find('\n', start);
        if (end == std::string::npos) end = data.size();
        if (end > start) files.emplace_back(data.substr(start, end - start));
        start = end + 1;
      }
      channel_->InvokeMethod("openFiles", std::make_unique<EncodableValue>(files));
      *result = TRUE;
      return true;
    }
  }
  return false;
}
