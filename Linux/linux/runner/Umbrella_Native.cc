
#include "Umbrella_Native.h"

#include <arpa/inet.h>
#include <ifaddrs.h>
#include <limits.h>
#include <net/if.h>
#include <pwd.h>
#include <sys/sysinfo.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>

#include <cstring>
#include <string>
#include <vector>

namespace {

FlMethodChannel* g_channel = nullptr;
FlEventChannel* g_tray_channel = nullptr;
GtkWindow* g_window = nullptr;
char** g_dart_arguments = nullptr;

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
GtkStatusIcon* g_tray_icon = nullptr;
#pragma GCC diagnostic pop
GtkWidget* g_tray_menu = nullptr;
std::string g_connect_label = "اتصال به فیلترشکن";
std::string g_disconnect_label = "قطع اتصال";
bool g_connected = false;

std::string ArgString(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return "";
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return "";
  }
  return fl_value_get_string(value);
}

bool ArgBool(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
         fl_value_get_bool(value);
}

void Respond(FlMethodCall* call, FlValue* result) {
  g_autoptr(GError) error = nullptr;
  fl_method_call_respond_success(call, result, &error);
  if (result != nullptr) {
    fl_value_unref(result);
  }
}

void RespondBool(FlMethodCall* call, bool value) {
  Respond(call, fl_value_new_bool(value));
}

void RespondString(FlMethodCall* call, const std::string& value) {
  Respond(call, fl_value_new_string(value.c_str()));
}

std::string ExePath() {
  char path[PATH_MAX];
  ssize_t length = readlink("/proc/self/exe", path, sizeof(path) - 1);
  if (length <= 0) {
    return "";
  }
  path[length] = '\0';
  return path;
}

std::string HomeDir() {
  const char* home = g_getenv("HOME");
  if (home != nullptr && home[0] != '\0') {
    return home;
  }
  struct passwd* pw = getpwuid(getuid());
  return pw != nullptr && pw->pw_dir != nullptr ? pw->pw_dir : "";
}

std::string DataDir() {
  const char* xdg = g_getenv("XDG_DATA_HOME");
  if (xdg != nullptr && xdg[0] != '\0') {
    return std::string(xdg) + "/Umbrella";
  }
  return HomeDir() + "/.local/share/Umbrella";
}

std::string ReadTrimmed(const char* path) {
  g_autofree gchar* contents = nullptr;
  if (!g_file_get_contents(path, &contents, nullptr, nullptr)) {
    return "";
  }
  std::string text = contents;
  while (!text.empty() &&
         (text.back() == '\n' || text.back() == '\r' || text.back() == ' ')) {
    text.pop_back();
  }
  return text;
}

bool PrimaryInterface(std::string* adapter, std::string* ip) {
  struct ifaddrs* list = nullptr;
  if (getifaddrs(&list) != 0) {
    return false;
  }
  bool found = false;
  for (struct ifaddrs* item = list; item != nullptr; item = item->ifa_next) {
    if (item->ifa_addr == nullptr ||
        item->ifa_addr->sa_family != AF_INET ||
        (item->ifa_flags & IFF_LOOPBACK) != 0 ||
        (item->ifa_flags & IFF_UP) == 0) {
      continue;
    }
    char buffer[INET_ADDRSTRLEN];
    auto* addr = reinterpret_cast<struct sockaddr_in*>(item->ifa_addr);
    if (inet_ntop(AF_INET, &addr->sin_addr, buffer, sizeof(buffer)) ==
        nullptr) {
      continue;
    }
    *adapter = item->ifa_name;
    *ip = buffer;
    found = true;
    break;
  }
  freeifaddrs(list);
  return found;
}

void SendTrayEvent(const char* event) {
  if (g_tray_channel == nullptr) {
    return;
  }
  g_autoptr(FlValue) value = fl_value_new_string(event);
  g_autoptr(GError) error = nullptr;
  fl_event_channel_send(g_tray_channel, value, nullptr, &error);
}

void OnTrayMenuItem(GtkMenuItem* item, gpointer user_data) {
  SendTrayEvent(static_cast<const char*>(user_data));
}

void RebuildTrayMenu() {
  if (g_tray_menu != nullptr) {
    gtk_widget_destroy(g_tray_menu);
  }
  g_tray_menu = gtk_menu_new();
  auto add_item = [](const std::string& label, const char* event) {
    GtkWidget* item = gtk_menu_item_new_with_label(label.c_str());
    g_signal_connect(item, "activate", G_CALLBACK(OnTrayMenuItem),
                     const_cast<char*>(event));
    gtk_menu_shell_append(GTK_MENU_SHELL(g_tray_menu), item);
  };
  add_item("نمایش برنامه", "show");
  add_item(g_connected ? g_disconnect_label : g_connect_label, "toggle");
  add_item("سرورها", "servers");
  add_item("تنظیمات", "settings");
  gtk_menu_shell_append(GTK_MENU_SHELL(g_tray_menu),
                        gtk_separator_menu_item_new());
  add_item("خروج", "quit");
  gtk_widget_show_all(g_tray_menu);
}

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
void OnTrayActivate(GtkStatusIcon* icon, gpointer user_data) {
  SendTrayEvent("show");
}

void OnTrayPopup(GtkStatusIcon* icon, guint button, guint activate_time,
                 gpointer user_data) {
  RebuildTrayMenu();
  gtk_menu_popup(GTK_MENU(g_tray_menu), nullptr, nullptr,
                 gtk_status_icon_position_menu, icon, button, activate_time);
}

bool TrayInit() {
  if (g_tray_icon != nullptr) {
    return gtk_status_icon_is_embedded(g_tray_icon);
  }
  g_tray_icon = gtk_status_icon_new_from_icon_name("ir.umbrella.vpn");
  if (g_tray_icon == nullptr) {
    return false;
  }
  gtk_status_icon_set_tooltip_text(g_tray_icon, "UmbrellaVPN");
  gtk_status_icon_set_visible(g_tray_icon, TRUE);
  g_signal_connect(g_tray_icon, "activate", G_CALLBACK(OnTrayActivate),
                   nullptr);
  g_signal_connect(g_tray_icon, "popup-menu", G_CALLBACK(OnTrayPopup),
                   nullptr);
  for (int i = 0; i < 40 && !gtk_status_icon_is_embedded(g_tray_icon); i++) {
    while (g_main_context_iteration(nullptr, FALSE)) {
    }
    g_usleep(20000);
  }
  return gtk_status_icon_is_embedded(g_tray_icon);
}
#pragma GCC diagnostic pop

bool SpawnElevated(const std::vector<std::string>& argv) {
  std::vector<char*> raw;
  raw.reserve(argv.size() + 1);
  for (const std::string& arg : argv) {
    raw.push_back(const_cast<char*>(arg.c_str()));
  }
  raw.push_back(nullptr);
  GPid child = 0;
  g_autoptr(GError) error = nullptr;
  gboolean ok = g_spawn_async(nullptr, raw.data(), nullptr,
                              G_SPAWN_SEARCH_PATH, nullptr, nullptr, &child,
                              &error);
  if (ok && child != 0) {
    g_spawn_close_pid(child);
  }
  return ok;
}

std::vector<std::string> PreservedEnv() {
  static const char* keys[] = {"HOME",
                               "XDG_DATA_HOME",
                               "XDG_CONFIG_HOME",
                               "XDG_CACHE_HOME",
                               "DISPLAY",
                               "XAUTHORITY",
                               "WAYLAND_DISPLAY",
                               "XDG_RUNTIME_DIR",
                               "DBUS_SESSION_BUS_ADDRESS",
                               "LANG"};
  std::vector<std::string> env;
  for (const char* key : keys) {
    const char* value = g_getenv(key);
    if (value != nullptr && value[0] != '\0') {
      env.push_back(std::string(key) + "=" + value);
    }
  }
  return env;
}

FlValue* DeviceInfo() {
  FlValue* map = fl_value_new_map();
  char hostname[256] = "";
  gethostname(hostname, sizeof(hostname) - 1);
  struct utsname uts;
  uname(&uts);
  struct sysinfo info;
  sysinfo(&info);
  std::string adapter;
  std::string ip;
  PrimaryInterface(&adapter, &ip);
  const char* user = g_getenv("USER");
  fl_value_set_string_take(map, "hostname", fl_value_new_string(hostname));
  fl_value_set_string_take(map, "username",
                           fl_value_new_string(user != nullptr ? user : ""));
  fl_value_set_string_take(map, "os", fl_value_new_string("Linux"));
  fl_value_set_string_take(map, "osDisplayVersion",
                           fl_value_new_string(uts.release));
  fl_value_set_string_take(
      map, "arch",
      fl_value_new_string(std::strstr(uts.machine, "aarch64") != nullptr ||
                                  std::strstr(uts.machine, "arm") != nullptr
                              ? "arm64"
                              : "x64"));
  fl_value_set_string_take(
      map, "machineId",
      fl_value_new_string(ReadTrimmed("/etc/machine-id").c_str()));
  fl_value_set_string_take(map, "cpuCores",
                           fl_value_new_int(get_nprocs()));
  fl_value_set_string_take(
      map, "ramTotalMb",
      fl_value_new_int(static_cast<int64_t>(info.totalram) *
                       info.mem_unit / (1024 * 1024)));
  fl_value_set_string_take(
      map, "ramUsedMb",
      fl_value_new_int(static_cast<int64_t>(info.totalram - info.freeram) *
                       info.mem_unit / (1024 * 1024)));
  fl_value_set_string_take(map, "uptimeSeconds",
                           fl_value_new_int(info.uptime));
  fl_value_set_string_take(map, "adapterName",
                           fl_value_new_string(adapter.c_str()));
  fl_value_set_string_take(map, "localIp", fl_value_new_string(ip.c_str()));
  fl_value_set_string_take(map, "elevated",
                           fl_value_new_bool(geteuid() == 0));
  return map;
}

FlValue* PowerStatus() {
  FlValue* map = fl_value_new_map();
  bool has_battery = false;
  bool on_battery = false;
  int percent = -1;
  g_autoptr(GDir) dir = g_dir_open("/sys/class/power_supply", 0, nullptr);
  if (dir != nullptr) {
    const gchar* name;
    while ((name = g_dir_read_name(dir)) != nullptr) {
      std::string base = std::string("/sys/class/power_supply/") + name;
      if (ReadTrimmed((base + "/type").c_str()) != "Battery") {
        continue;
      }
      has_battery = true;
      percent = std::atoi(ReadTrimmed((base + "/capacity").c_str()).c_str());
      on_battery = ReadTrimmed((base + "/status").c_str()) == "Discharging";
    }
  }
  fl_value_set_string_take(map, "known", fl_value_new_bool(true));
  fl_value_set_string_take(map, "hasBattery", fl_value_new_bool(has_battery));
  fl_value_set_string_take(map, "onBattery", fl_value_new_bool(on_battery));
  fl_value_set_string_take(map, "energySaver", fl_value_new_bool(false));
  fl_value_set_string_take(map, "isLaptop", fl_value_new_bool(has_battery));
  fl_value_set_string_take(map, "batteryPercent", fl_value_new_int(percent));
  return map;
}

void MethodCallHandler(FlMethodChannel* channel, FlMethodCall* call,
                       gpointer user_data) {
  const std::string method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);

  if (method == "isElevated") {
    RespondBool(call, geteuid() == 0);
  } else if (method == "exePath") {
    RespondString(call, ExePath());
  } else if (method == "dataDir") {
    RespondString(call, DataDir());
  } else if (method == "primaryWorkArea") {
    GdkDisplay* display = gdk_display_get_default();
    GdkMonitor* monitor =
        display != nullptr ? gdk_display_get_primary_monitor(display)
                           : nullptr;
    if (monitor == nullptr && display != nullptr &&
        gdk_display_get_n_monitors(display) > 0) {
      monitor = gdk_display_get_monitor(display, 0);
    }
    if (monitor == nullptr) {
      Respond(call, nullptr);
      return;
    }
    GdkRectangle area;
    gdk_monitor_get_workarea(monitor, &area);
    FlValue* map = fl_value_new_map();
    fl_value_set_string_take(map, "width", fl_value_new_float(area.width));
    fl_value_set_string_take(map, "height", fl_value_new_float(area.height));
    Respond(call, map);
  } else if (method == "processCpuTimeUs") {
    struct timespec ts;
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts);
    Respond(call, fl_value_new_int(static_cast<int64_t>(ts.tv_sec) * 1000000 +
                                   ts.tv_nsec / 1000));
  } else if (method == "powerStatus") {
    Respond(call, PowerStatus());
  } else if (method == "deviceInfo") {
    Respond(call, DeviceInfo());
  } else if (method == "localIp" || method == "adapterName") {
    std::string adapter;
    std::string ip;
    PrimaryInterface(&adapter, &ip);
    RespondString(call, method == "localIp" ? ip : adapter);
  } else if (method == "networkState") {
    std::string adapter;
    std::string ip;
    bool online = PrimaryInterface(&adapter, &ip);
    FlValue* map = fl_value_new_map();
    fl_value_set_string_take(map, "online", fl_value_new_bool(online));
    fl_value_set_string_take(map, "adapter",
                             fl_value_new_string(adapter.c_str()));
    fl_value_set_string_take(map, "ip", fl_value_new_string(ip.c_str()));
    fl_value_set_string_take(
        map, "fingerprint",
        fl_value_new_string((adapter + "|" + ip).c_str()));
    Respond(call, map);
  } else if (method == "foregroundProcess") {
    RespondString(call, "");
  } else if (method == "trayInit") {
    RespondBool(call, TrayInit());
  } else if (method == "trayIcon") {
    std::string path = ArgString(args, "path");
    bool ok = false;
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
    if (g_tray_icon != nullptr && !path.empty()) {
      gtk_status_icon_set_from_file(g_tray_icon, path.c_str());
      ok = gtk_status_icon_is_embedded(g_tray_icon);
    }
#pragma GCC diagnostic pop
    RespondBool(call, ok);
  } else if (method == "trayTooltip") {
    std::string text = ArgString(args, "text");
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
    if (g_tray_icon != nullptr) {
      gtk_status_icon_set_tooltip_text(g_tray_icon, text.c_str());
    }
#pragma GCC diagnostic pop
    RespondBool(call, g_tray_icon != nullptr);
  } else if (method == "trayMenu") {
    g_connect_label = ArgString(args, "connectLabel");
    g_disconnect_label = ArgString(args, "disconnectLabel");
    g_connected = ArgBool(args, "connected");
    RespondBool(call, g_tray_icon != nullptr);
  } else if (method == "trayBalloon") {
    bool ok = false;
    if (g_window != nullptr) {
      GtkApplication* app = gtk_window_get_application(g_window);
      if (app != nullptr) {
        GNotification* notification =
            g_notification_new(ArgString(args, "title").c_str());
        g_notification_set_body(notification, ArgString(args, "body").c_str());
        g_application_send_notification(G_APPLICATION(app), "umbrella-tray",
                                        notification);
        g_object_unref(notification);
        ok = true;
      }
    }
    RespondBool(call, ok);
  } else if (method == "trayDestroy") {
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
    if (g_tray_icon != nullptr) {
      gtk_status_icon_set_visible(g_tray_icon, FALSE);
      g_object_unref(g_tray_icon);
      g_tray_icon = nullptr;
    }
#pragma GCC diagnostic pop
    RespondBool(call, true);
  } else if (method == "relaunchElevated") {
    std::vector<std::string> argv = {"pkexec", "env"};
    for (const std::string& item : PreservedEnv()) {
      argv.push_back(item);
    }
    argv.push_back(ExePath());
    if (g_dart_arguments != nullptr) {
      for (int i = 0; g_dart_arguments[i] != nullptr; i++) {
        argv.push_back(g_dart_arguments[i]);
      }
    }
    RespondBool(call, SpawnElevated(argv));
  } else if (method == "runElevated") {
    std::vector<std::string> argv = {"pkexec", ArgString(args, "exe")};
    std::string extra = ArgString(args, "args");
    if (!extra.empty()) {
      g_auto(GStrv) parts = g_strsplit(extra.c_str(), " ", -1);
      for (int i = 0; parts[i] != nullptr; i++) {
        if (parts[i][0] != '\0') {
          argv.push_back(parts[i]);
        }
      }
    }
    RespondBool(call, SpawnElevated(argv));
  } else if (method == "killSwitchEnable" || method == "killSwitchDisable" ||
             method == "killSwitchActive") {
    RespondBool(call, false);
  } else if (method == "dpapiProtect" || method == "dpapiUnprotect") {
    g_autoptr(GError) error = nullptr;
    fl_method_call_respond_error(call, "unavailable",
                                 "No OS keyring binding on Linux", nullptr,
                                 &error);
  } else if (method == "capabilities") {
    FlValue* map = fl_value_new_map();
    fl_value_set_string_take(map, "platform", fl_value_new_string("linux"));
    fl_value_set_string_take(map, "tray",
                             fl_value_new_bool(g_tray_icon != nullptr));
    fl_value_set_string_take(map, "elevated",
                             fl_value_new_bool(geteuid() == 0));
    Respond(call, map);
  } else {
    g_autoptr(GError) error = nullptr;
    fl_method_call_respond_not_implemented(call, &error);
  }
}

FlMethodErrorResponse* TrayListen(FlEventChannel* channel, FlValue* args,
                                  gpointer user_data) {
  return nullptr;
}

FlMethodErrorResponse* TrayCancel(FlEventChannel* channel, FlValue* args,
                                  gpointer user_data) {
  return nullptr;
}

}

void umbrella_native_register(FlView* view, GtkWindow* window,
                              char** dart_arguments) {
  g_window = window;
  g_dart_arguments = dart_arguments;
  FlBinaryMessenger* messenger =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_channel = fl_method_channel_new(messenger, "ir.umbrella.app/native",
                                    FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(g_channel, MethodCallHandler,
                                            nullptr, nullptr);
  g_tray_channel = fl_event_channel_new(messenger, "ir.umbrella.app/tray",
                                        FL_METHOD_CODEC(codec));
  fl_event_channel_set_stream_handlers(g_tray_channel, TrayListen, TrayCancel,
                                       nullptr, nullptr);
}
