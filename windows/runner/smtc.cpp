#include "smtc.h"

#include <flutter/standard_method_codec.h>
#include <shcore.h>
#include <shlwapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Storage.Streams.h>

#pragma comment(lib, "windowsapp.lib")
#pragma comment(lib, "shcore.lib")
#pragma comment(lib, "shlwapi.lib")

namespace wm = winrt::Windows::Media;
namespace wss = winrt::Windows::Storage::Streams;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return {};
  int len = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
  std::wstring out(len, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), out.data(), len);
  return out;
}

const EncodableValue* Find(const EncodableMap& m, const char* key) {
  auto it = m.find(EncodableValue(key));
  return it == m.end() ? nullptr : &it->second;
}

std::string GetString(const EncodableMap& m, const char* key) {
  auto v = Find(m, key);
  if (v && std::holds_alternative<std::string>(*v)) return std::get<std::string>(*v);
  return {};
}

bool GetBool(const EncodableMap& m, const char* key, bool def) {
  auto v = Find(m, key);
  if (v && std::holds_alternative<bool>(*v)) return std::get<bool>(*v);
  return def;
}

int64_t GetInt(const EncodableMap& m, const char* key) {
  auto v = Find(m, key);
  if (!v) return 0;
  if (std::holds_alternative<int32_t>(*v)) return std::get<int32_t>(*v);
  if (std::holds_alternative<int64_t>(*v)) return std::get<int64_t>(*v);
  return 0;
}

// Кнопки кодуються індексом, щоб передати їх через PostMessage.
const char* kButtons[] = {"play", "pause", "stop", "next", "previous", "toggle"};

}  // namespace

struct Smtc::Impl {
  HWND hwnd = nullptr;
  wm::SystemMediaTransportControls controls{nullptr};
  winrt::event_token token{};
};

Smtc::Smtc(HWND hwnd, flutter::BinaryMessenger* messenger)
    : impl_(std::make_unique<Impl>()) {
  impl_->hwnd = hwnd;
  try {
    auto interop = winrt::get_activation_factory<wm::SystemMediaTransportControls,
                                                 ISystemMediaTransportControlsInterop>();
    winrt::check_hresult(interop->GetForWindow(
        hwnd, winrt::guid_of<wm::SystemMediaTransportControls>(),
        winrt::put_abi(impl_->controls)));
    auto& c = impl_->controls;
    c.IsEnabled(false);
    c.IsPlayEnabled(true);
    c.IsPauseEnabled(true);
    c.IsStopEnabled(true);
    c.IsNextEnabled(true);
    c.IsPreviousEnabled(true);
    c.DisplayUpdater().Type(wm::MediaPlaybackType::Music);
    impl_->token = c.ButtonPressed(
        [hwnd](const wm::SystemMediaTransportControls&,
               const wm::SystemMediaTransportControlsButtonPressedEventArgs& args) {
          WPARAM idx = 5;
          switch (args.Button()) {
            case wm::SystemMediaTransportControlsButton::Play: idx = 0; break;
            case wm::SystemMediaTransportControlsButton::Pause: idx = 1; break;
            case wm::SystemMediaTransportControlsButton::Stop: idx = 2; break;
            case wm::SystemMediaTransportControlsButton::Next: idx = 3; break;
            case wm::SystemMediaTransportControlsButton::Previous: idx = 4; break;
            default: return;
          }
          PostMessage(hwnd, kSmtcButtonMessage, idx, 0);
        });
  } catch (...) {
    impl_->controls = nullptr;
  }

  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "pulse/smtc", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    auto& c = impl_->controls;
    if (!c) {
      result->Success();
      return;
    }
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    EncodableMap empty;
    const EncodableMap& a = args ? *args : empty;
    try {
      const auto& m = call.method_name();
      if (m == "update") {
        auto updater = c.DisplayUpdater();
        updater.ClearAll();
        updater.Type(wm::MediaPlaybackType::Music);
        auto props = updater.MusicProperties();
        props.Title(winrt::hstring(Utf8ToWide(GetString(a, "title"))));
        props.Artist(winrt::hstring(Utf8ToWide(GetString(a, "artist"))));
        props.AlbumTitle(winrt::hstring(Utf8ToWide(GetString(a, "album"))));
        auto cover = GetString(a, "cover");
        if (!cover.empty()) {
          // Синхронне відкриття файлу (без async/.get() у STA-потоці).
          IStream* stream = nullptr;
          if (SUCCEEDED(SHCreateStreamOnFileEx(Utf8ToWide(cover).c_str(),
                                               STGM_READ | STGM_SHARE_DENY_NONE, 0,
                                               FALSE, nullptr, &stream))) {
            wss::IRandomAccessStream ras{nullptr};
            if (SUCCEEDED(CreateRandomAccessStreamOverStream(
                    stream, BSOS_DEFAULT, winrt::guid_of<wss::IRandomAccessStream>(),
                    winrt::put_abi(ras)))) {
              updater.Thumbnail(wss::RandomAccessStreamReference::CreateFromStream(ras));
            }
            stream->Release();
          }
        }
        updater.Update();
        c.IsEnabled(true);
      } else if (m == "state") {
        c.PlaybackStatus(GetBool(a, "playing", false)
                             ? wm::MediaPlaybackStatus::Playing
                             : wm::MediaPlaybackStatus::Paused);
      } else if (m == "buttons") {
        c.IsNextEnabled(GetBool(a, "next", true));
        c.IsPreviousEnabled(GetBool(a, "previous", true));
      } else if (m == "timeline") {
        wm::SystemMediaTransportControlsTimelineProperties t;
        using ms = std::chrono::milliseconds;
        t.StartTime(winrt::Windows::Foundation::TimeSpan(0));
        t.MinSeekTime(winrt::Windows::Foundation::TimeSpan(0));
        t.Position(std::chrono::duration_cast<winrt::Windows::Foundation::TimeSpan>(
            ms(GetInt(a, "position"))));
        auto end = std::chrono::duration_cast<winrt::Windows::Foundation::TimeSpan>(
            ms(GetInt(a, "duration")));
        t.EndTime(end);
        t.MaxSeekTime(end);
        c.UpdateTimelineProperties(t);
      } else if (m == "clear") {
        c.DisplayUpdater().ClearAll();
        c.PlaybackStatus(wm::MediaPlaybackStatus::Stopped);
        c.IsEnabled(false);
      } else {
        result->NotImplemented();
        return;
      }
    } catch (...) {
    }
    result->Success();
  });
}

Smtc::~Smtc() {
  if (impl_ && impl_->controls) {
    try {
      impl_->controls.ButtonPressed(impl_->token);
      impl_->controls.IsEnabled(false);
    } catch (...) {
    }
  }
}

void Smtc::DispatchButton(WPARAM button) {
  if (button >= std::size(kButtons) || !channel_) return;
  channel_->InvokeMethod("button", std::make_unique<EncodableValue>(kButtons[button]));
}
