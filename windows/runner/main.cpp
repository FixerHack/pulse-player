#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "system_channel.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  // «pulse.exe --quit» — інсталятор просить запущену копію завершитися.
  bool quit = false;
  for (const auto& a : GetCommandLineArguments()) {
    if (a == "--quit") quit = true;
  }

  // Лише одна копія застосунку: друга просто показує вікно першої.
  HANDLE instance_mutex = ::CreateMutexW(nullptr, TRUE, L"Pulse.MusicPlayer.SingleInstance");
  if (instance_mutex && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Pulse");
    if (existing) {
      // Передаємо файли (або --quit) з командного рядка першій копії.
      std::string joined;
      for (const auto& a : GetCommandLineArguments()) {
        if (!joined.empty()) joined += '\n';
        joined += a;
      }
      if (!joined.empty()) {
        COPYDATASTRUCT cds{kOpenFilesCopyData, static_cast<DWORD>(joined.size()), joined.data()};
        ::SendMessageW(existing, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&cds));
      }
      if (!quit) {
        ::ShowWindow(existing, SW_SHOW);
        if (::IsIconic(existing)) ::ShowWindow(existing, SW_RESTORE);
        ::SetForegroundWindow(existing);
      }
    }
    return EXIT_SUCCESS;
  }
  // Без запущеної копії --quit нічого не відкриває.
  if (quit) return EXIT_SUCCESS;

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 800);
  if (!window.Create(L"Pulse", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // До цього моменту Dart уже зберіг усі дані й закрив базу (_quit у main.dart).
  // Звичайне руйнування вікна падає у flutter_windows.dll через плагін відео, і процес ще
  // з десяток секунд висить у звіті про помилку, не даючи запустити Pulse знову.
  ::TerminateProcess(::GetCurrentProcess(), EXIT_SUCCESS);
  return EXIT_SUCCESS;
}
