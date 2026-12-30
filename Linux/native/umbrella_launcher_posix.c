
#define _POSIX_C_SOURCE 200809L
#define _DEFAULT_SOURCE 1

#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

#ifndef UMBRELLA_CORE_LIBRARY
#ifdef __APPLE__
#define UMBRELLA_CORE_LIBRARY "libUmbrellaCore.dylib"
#else
#define UMBRELLA_CORE_LIBRARY "libUmbrellaCore.so"
#endif
#endif

#ifndef UMBRELLA_CORE_LIBRARY_LEGACY
#ifdef __APPLE__
#define UMBRELLA_CORE_LIBRARY_LEGACY "libhiddify-core.dylib"
#else
#define UMBRELLA_CORE_LIBRARY_LEGACY "libhiddify-core.so"
#endif
#endif

typedef char *(*parse_cli_fn)(int argc, char **argv);

static void report(const char *text) {
  fprintf(stderr, "%s\n", text);
  fflush(stderr);
}

static bool executable_dir(char *out, size_t out_size) {
  char path[PATH_MAX];
#ifdef __APPLE__
  uint32_t size = sizeof(path);
  if (_NSGetExecutablePath(path, &size) != 0) {
    return false;
  }
  char resolved[PATH_MAX];
  if (realpath(path, resolved) != NULL) {
    if (strlen(resolved) >= sizeof(path)) {
      return false;
    }
    strcpy(path, resolved);
  }
#elif defined(__linux__)
  const ssize_t length = readlink("/proc/self/exe", path, sizeof(path) - 1);
  if (length <= 0 || (size_t)length >= sizeof(path) - 1) {
    return false;
  }
  path[length] = '\0';
#else
  return false;
#endif
  char *slash = strrchr(path, '/');
  if (slash == NULL) {
    return false;
  }
  if (slash == path) {
    slash[1] = '\0'; /* executable in "/" */
  } else {
    *slash = '\0';
  }
  if (strlen(path) >= out_size) {
    return false;
  }
  strcpy(out, path);
  return true;
}

static parse_cli_fn load_parse_cli(void) {
  char exe_dir[PATH_MAX];
  if (!executable_dir(exe_dir, sizeof(exe_dir))) {
    report("Umbrella: the install directory could not be determined. "
           "Reinstall the application with the official package.");
    return NULL;
  }

  static const char *const folders[] = {
      "cores/umbrella",
      "cores",
      "",
#ifdef __APPLE__
      "../Resources/cores/umbrella",
      "../Resources/cores",
      "../Resources",
#endif
  };
  static const char *const names[] = {UMBRELLA_CORE_LIBRARY,
                                      UMBRELLA_CORE_LIBRARY_LEGACY};

  for (size_t i = 0; i < sizeof(folders) / sizeof(folders[0]); i++) {
    for (size_t j = 0; j < sizeof(names) / sizeof(names[0]); j++) {
      char library_path[PATH_MAX];
      const int written =
          folders[i][0] == '\0'
              ? snprintf(library_path, sizeof(library_path), "%s/%s", exe_dir,
                         names[j])
              : snprintf(library_path, sizeof(library_path), "%s/%s/%s",
                         exe_dir, folders[i], names[j]);
      if (written < 0 || (size_t)written >= sizeof(library_path)) {
        continue;
      }
      if (access(library_path, F_OK) != 0) {
        continue;
      }
      void *core = dlopen(library_path, RTLD_NOW | RTLD_LOCAL);
      if (core == NULL) {
        char message[PATH_MAX + 256];
        snprintf(message, sizeof(message),
                 "Umbrella: the core library could not be loaded from\n%s\n"
                 "(%s). Reinstall the application with the official package.",
                 library_path, dlerror());
        report(message);
        return NULL;
      }
      dlerror(); /* clear any stale error */
      parse_cli_fn parse_cli =
          (parse_cli_fn)(void *)dlsym(core, "parseCli");
      if (parse_cli == NULL) {
        report("Umbrella: the core library has no entry point. Reinstall "
               "the application with the official package.");
        return NULL;
      }
      return parse_cli;
    }
  }

  char message[PATH_MAX + 256];
  snprintf(message, sizeof(message),
           "Umbrella: the core library is missing from\n%s\n"
           "(expected in cores/umbrella). Reinstall the application with "
           "the official package.",
           exe_dir);
  report(message);
  return NULL;
}

static void *owner_watchdog_thread(void *parameter) {
  const pid_t owner = (pid_t)(long)parameter;
  for (;;) {
    if (kill(owner, 0) != 0 && errno == ESRCH) {
      break;
    }
    struct timespec pause_for = {0, 500 * 1000 * 1000};
    nanosleep(&pause_for, NULL);
  }
  raise(SIGINT);
  struct timespec grace = {0, 650 * 1000 * 1000};
  nanosleep(&grace, NULL);
  _exit(0);
  return NULL;
}

static void start_owner_watchdog(void) {
  const char *value = getenv("UMBRELLA_OWNER_PID");
  if (value == NULL || value[0] == '\0') {
    return;
  }
  char *end = NULL;
  errno = 0;
  const long parsed = strtol(value, &end, 10);
  if (errno != 0 || end == value || *end != '\0' || parsed <= 1 ||
      parsed == (long)getpid()) {
    return;
  }
  const pid_t owner = (pid_t)parsed;
  if (kill(owner, 0) != 0 && errno == ESRCH) {
    _exit(0); /* owner already gone before we even started */
  }
  pthread_t thread;
  if (pthread_create(&thread, NULL, owner_watchdog_thread,
                     (void *)(long)owner) == 0) {
    pthread_detach(thread);
  }
}

int main(int argc, char **argv) {
  start_owner_watchdog();
  if (argc > 1 && strcmp(argv[1], "srun") == 0) {
    if (setenv("ENABLE_DEPRECATED_LEGACY_DNS_RULE_STRATEGY", "true", 1) != 0) {
      report("Umbrella: could not prepare the core compatibility "
             "environment.");
      return 1;
    }
  }
  const parse_cli_fn parse_cli = load_parse_cli();
  if (parse_cli == NULL) {
    return 3;
  }
  const char *result = parse_cli(argc, argv);
  if (result != NULL) {
    fputs(result, stdout);
    fputc('\n', stdout);
    fflush(stdout);
  }
  return 0;
}
