#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shellapi.h>
#include <shobjidl_core.h>
#include <windows.h>

#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kMutexName[] = L"Global\\UmbrellaVPN.Desktop.SingleInstance";
constexpr wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kWindowTitle[] =
    L"\u0641\u06cc\u0644\u062a\u0631\u0634\u06a9\u0646 "
    L"\u0622\u0645\u0628\u0631\u0644\u0627";

void FocusExistingWindow() {
  HWND existing = FindWindowW(kWindowClassName, kWindowTitle);
  if (existing == nullptr) {
    return;
  }
  if (!IsWindowVisible(existing)) {
    ShowWindow(existing, SW_SHOW);
  }
  if (IsIconic(existing)) {
    ShowWindow(existing, SW_RESTORE);
  }
  SetForegroundWindow(existing);
  FLASHWINFO info = {sizeof(FLASHWINFO), existing, FLASHW_ALL, 3, 0};
  FlashWindowEx(&info);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  bool has_autostart = false;
  bool has_minimized = false;
  bool has_elevated = false;
  for (const std::string& arg : command_line_arguments) {
    if (arg == "--autostart") {
      has_autostart = true;
    } else if (arg == "--minimized") {
      has_minimized = true;
    } else if (arg == "--elevated") {
      has_elevated = true;
    }
  }

  HANDLE mutex = CreateMutexW(nullptr, TRUE, kMutexName);
  const DWORD mutex_error = GetLastError();
  if ((mutex != nullptr && mutex_error == ERROR_ALREADY_EXISTS) ||
      (mutex == nullptr && mutex_error == ERROR_ACCESS_DENIED)) {
    if (has_elevated && mutex != nullptr) {
      const DWORD wait = WaitForSingleObject(mutex, 15000);
      if (wait != WAIT_OBJECT_0 && wait != WAIT_ABANDONED) {
        FocusExistingWindow();
        CloseHandle(mutex);
        return EXIT_SUCCESS;
      }
    } else {
      if (!has_autostart) {
        FocusExistingWindow();
      }
      CloseHandle(mutex);
      return EXIT_SUCCESS;
    }
  }

  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  ::SetCurrentProcessExplicitAppUserModelID(L"Umbrella.VPN.Desktop");

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, has_autostart || has_minimized);
  Win32Window::Point origin(0, 0);
  Win32Window::Size size(1280, 820);
  if (!window.Create(kWindowTitle, origin, size)) {
    ::CoUninitialize();
    if (mutex != nullptr) {
      ReleaseMutex(mutex);
      CloseHandle(mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();

  if (mutex != nullptr) {
    ReleaseMutex(mutex);
    CloseHandle(mutex);
  }

  return EXIT_SUCCESS;
}
