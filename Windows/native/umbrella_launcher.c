
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#ifdef _WIN32
#ifndef UNICODE
#define UNICODE
#endif
#include <windows.h>
#include <shellapi.h>

#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "user32.lib")

#ifndef UMBRELLA_CORE_LIBRARY
#define UMBRELLA_CORE_LIBRARY L"UmbrellaCore.dll"
#endif
#ifndef UMBRELLA_CORE_LIBRARY_LEGACY
#define UMBRELLA_CORE_LIBRARY_LEGACY L"hiddify-core.dll"
#endif

typedef char *(*parse_cli_fn)(int argc, char **argv);

static void report(const wchar_t *text) {
  fwprintf(stderr, L"%ls\n", text);
  fflush(stderr);
#ifdef UMBRELLA_LAUNCHER_GUI
  MessageBoxW(NULL, text, L"Umbrella", MB_OK | MB_ICONERROR);
#endif
}

static parse_cli_fn load_parse_cli(void) {
  wchar_t exe_path[MAX_PATH * 2];
  const DWORD length = GetModuleFileNameW(NULL, exe_path, MAX_PATH * 2);
  if (length == 0 || length >= MAX_PATH * 2) {
    return NULL;
  }
  wchar_t *slash = wcsrchr(exe_path, L'\\');
  if (!slash) {
    return NULL;
  }
  slash[1] = 0;  // پوشه فایل اجرایی
  const size_t root_length = wcslen(exe_path);

  const wchar_t *const folders[] = {L"cores\\umbrella\\", L"cores\\", L""};
  const size_t folder_count = sizeof(folders) / sizeof(folders[0]);
  const wchar_t *const names[] = {UMBRELLA_CORE_LIBRARY,
                                  UMBRELLA_CORE_LIBRARY_LEGACY};
  const size_t name_count = sizeof(names) / sizeof(names[0]);

  for (size_t i = 0; i < folder_count; i++) {
    wchar_t folder[MAX_PATH * 2];
    if (root_length + wcslen(folders[i]) >= MAX_PATH * 2) {
      continue;
    }
    wcscpy_s(folder, MAX_PATH * 2, exe_path);
    wcscat_s(folder, MAX_PATH * 2, folders[i]);

    for (size_t j = 0; j < name_count; j++) {
      wchar_t library_path[MAX_PATH * 2];
      if (wcslen(folder) + wcslen(names[j]) >= MAX_PATH * 2) {
        continue;
      }
      wcscpy_s(library_path, MAX_PATH * 2, folder);
      wcscat_s(library_path, MAX_PATH * 2, names[j]);
      if (GetFileAttributesW(library_path) == INVALID_FILE_ATTRIBUTES) {
        continue;
      }
      SetDllDirectoryW(folder);
      HMODULE core =
          LoadLibraryExW(library_path, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
      if (!core) {
        wchar_t message[MAX_PATH * 3];
        swprintf(message, MAX_PATH * 3,
                 L"Umbrella: the core library could not be loaded from\n%ls\n"
                 L"(error %lu). Reinstall the application with the official "
                 L"setup file.",
                 folder, (unsigned long)GetLastError());
        report(message);
        return NULL;
      }
      parse_cli_fn parse_cli =
          (parse_cli_fn)(void *)GetProcAddress(core, "parseCli");
      if (!parse_cli) {
        report(L"Umbrella: the core library has no entry point. Reinstall the "
               L"application with the official setup file.");
      }
      return parse_cli;
    }
  }

  wchar_t message[MAX_PATH * 3];
  swprintf(message, MAX_PATH * 3,
           L"Umbrella: the core library is missing from\n%ls\n"
           L"(expected in cores\\umbrella). Reinstall the application with the "
           L"official setup file.",
           exe_path);
  report(message);
  return NULL;
}

static char *to_utf8(const wchar_t *wide) {
  int size = WideCharToMultiByte(CP_UTF8, 0, wide, -1, NULL, 0, NULL, NULL);
  char *text = (char *)malloc(size > 0 ? (size_t)size : 1);
  if (!text) {
    return NULL;
  }
  if (size > 0) {
    WideCharToMultiByte(CP_UTF8, 0, wide, -1, text, size, NULL, NULL);
  } else {
    text[0] = 0;
  }
  return text;
}

static char **utf8_arguments(int *argc) {
  wchar_t **wide = CommandLineToArgvW(GetCommandLineW(), argc);
  if (!wide || *argc < 1) {
    return NULL;
  }
  char **argv = (char **)calloc((size_t)*argc + 1, sizeof(char *));
  if (!argv) {
    LocalFree(wide);
    return NULL;
  }
  for (int i = 0; i < *argc; i++) {
    argv[i] = to_utf8(wide[i]);
    if (!argv[i]) {
      LocalFree(wide);
      return NULL;
    }
  }
  LocalFree(wide);
  return argv;
}

static int contains_wide_insensitive(const wchar_t *haystack,
                                     const wchar_t *needle) {
  const size_t needle_length = wcslen(needle);
  if (needle_length == 0) {
    return 0;
  }
  for (const wchar_t *p = haystack; *p != L'\0'; p++) {
    if (_wcsnicmp(p, needle, needle_length) == 0) {
      return 1;
    }
  }
  return 0;
}

static void clear_loopback_proxy(void) {
  HKEY key = NULL;
  if (RegOpenKeyExW(
          HKEY_CURRENT_USER,
          L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings", 0,
          KEY_QUERY_VALUE | KEY_SET_VALUE, &key) != ERROR_SUCCESS) {
    return;
  }
  DWORD enabled = 0;
  DWORD size = sizeof(enabled);
  DWORD type = 0;
  if (RegQueryValueExW(key, L"ProxyEnable", NULL, &type, (LPBYTE)&enabled,
                       &size) == ERROR_SUCCESS &&
      type == REG_DWORD && enabled != 0) {
    wchar_t server[256] = {0};
    DWORD server_size = sizeof(server) - sizeof(wchar_t);
    DWORD server_type = 0;
    if (RegQueryValueExW(key, L"ProxyServer", NULL, &server_type,
                         (LPBYTE)server, &server_size) == ERROR_SUCCESS &&
        server_type == REG_SZ &&
        (contains_wide_insensitive(server, L"127.0.0.1:") ||
         contains_wide_insensitive(server, L"localhost:") ||
         contains_wide_insensitive(server, L"[::1]:") != 0)) {
      DWORD zero = 0;
      RegSetValueExW(key, L"ProxyEnable", 0, REG_DWORD, (const BYTE *)&zero,
                     sizeof(zero));
      RegDeleteValueW(key, L"ProxyOverride");
    }
  }
  RegCloseKey(key);
}

static BOOL WINAPI on_console_ctrl(DWORD ctrl_type) {
  if (ctrl_type == CTRL_CLOSE_EVENT || ctrl_type == CTRL_LOGOFF_EVENT ||
      ctrl_type == CTRL_SHUTDOWN_EVENT) {
    clear_loopback_proxy();
  }
  return FALSE;
}

static DWORD WINAPI owner_watchdog_thread(LPVOID parameter) {
  HANDLE owner = (HANDLE)parameter;
  WaitForSingleObject(owner, INFINITE);
  CloseHandle(owner);
  clear_loopback_proxy();
#if !defined(UMBRELLA_LAUNCHER_GUI)
  GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0);
  Sleep(650);
#endif
  TerminateProcess(GetCurrentProcess(), 0);
  return 0;
}

static void start_owner_watchdog(void) {
  wchar_t buffer[32] = {0};
  const DWORD length =
      GetEnvironmentVariableW(L"UMBRELLA_OWNER_PID", buffer, 32);
  if (length == 0 || length >= 32) {
    return;
  }
  wchar_t *end = NULL;
  const unsigned long parsed = wcstoul(buffer, &end, 10);
  if (end == buffer || *end != L'\0' || parsed == 0 || parsed > 0xFFFFFFFFUL) {
    return;
  }
  const DWORD owner_pid = (DWORD)parsed;
  if (owner_pid == GetCurrentProcessId()) {
    return;
  }
  HANDLE owner = OpenProcess(SYNCHRONIZE, FALSE, owner_pid);
  if (!owner) {
    if (GetLastError() == ERROR_INVALID_PARAMETER) {
      clear_loopback_proxy();
      TerminateProcess(GetCurrentProcess(), 0);
    }
    return;
  }
  if (WaitForSingleObject(owner, 0) == WAIT_OBJECT_0) {
    CloseHandle(owner);
    clear_loopback_proxy();
    TerminateProcess(GetCurrentProcess(), 0);
    return;
  }
  HANDLE thread =
      CreateThread(NULL, 0, owner_watchdog_thread, owner, 0, NULL);
  if (thread) {
    CloseHandle(thread);
  } else {
    CloseHandle(owner);
  }
}

static int run(int argc, char **argv) {
  if (!argv) {
    report(L"Umbrella: the command line could not be read.");
    return 1;
  }
#if !defined(UMBRELLA_LAUNCHER_GUI)
  SetConsoleCtrlHandler(on_console_ctrl, TRUE);
#endif
  start_owner_watchdog();
  if (argc > 1 && strcmp(argv[1], "srun") == 0) {
    if (!SetEnvironmentVariableW(
            L"ENABLE_DEPRECATED_LEGACY_DNS_RULE_STRATEGY", L"true")) {
      report(L"Umbrella: could not prepare the core compatibility environment.");
      return 1;
    }
  }
  parse_cli_fn parse_cli = load_parse_cli();
  if (!parse_cli) {
    return 3;
  }
#ifdef UMBRELLA_LAUNCHER_GUI
  if (argc < 2) {
    return 2;  // without a command there is nothing to do
  }
#endif
  const char *result = parse_cli(argc, argv);
#if !defined(UMBRELLA_LAUNCHER_GUI)
  if (result) {
    fputs(result, stdout);
    fputc('\n', stdout);
    fflush(stdout);
  }
  return 0;
#else
  return (result && result[0]) ? 1 : 0;  // parseCli returns "" on success
#endif
}

#if defined(UMBRELLA_LAUNCHER_GUI)
int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR command_line,
                    int show_command) {
  (void)instance;
  (void)previous;
  (void)command_line;
  (void)show_command;
  int argc = 0;
  char **argv = utf8_arguments(&argc);
  return run(argc, argv);
}
#else
int main(void) {
  int argc = 0;
  char **argv = utf8_arguments(&argc);
  return run(argc, argv);
}
#endif

#else  // macOS و لینوکس برای ساخت ویندوز لازم نیستند
int main(void) { return 1; }
#endif

