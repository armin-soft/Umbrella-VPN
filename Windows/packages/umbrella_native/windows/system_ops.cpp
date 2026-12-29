#include "system_ops.h"

#include <ws2tcpip.h>
#include <iphlpapi.h>
#include <ipifcons.h>
#include <netioapi.h>
#include <ras.h>
#include <raserror.h>
#include <shellapi.h>
#include <tlhelp32.h>
#include <wininet.h>
#include <wincrypt.h>
#include <winsvc.h>
#include <winver.h>
#include <icmpapi.h>
#include <netfw.h>
#include <oleauto.h>

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <cwctype>
#include <sstream>
#include <unordered_map>
#include <unordered_set>

#pragma comment(lib, "iphlpapi.lib")
#pragma comment(lib, "ws2_32.lib")
#pragma comment(lib, "wininet.lib")
#pragma comment(lib, "crypt32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "version.lib")

namespace umbrella {
namespace {

constexpr wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";

std::string ToUtf8(const std::wstring& value) {
  if (value.empty()) return std::string();
  int size = WideCharToMultiByte(CP_UTF8, 0, value.c_str(),
                                 static_cast<int>(value.size()), nullptr, 0,
                                 nullptr, nullptr);
  if (size <= 0) return std::string();
  std::string out(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.c_str(),
                      static_cast<int>(value.size()), out.data(), size,
                      nullptr, nullptr);
  return out;
}

std::wstring ToWide(const std::string& value) {
  if (value.empty()) return std::wstring();
  int size = MultiByteToWideChar(CP_UTF8, 0, value.c_str(),
                                 static_cast<int>(value.size()), nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.c_str(),
                      static_cast<int>(value.size()), out.data(), size);
  return out;
}

std::string Quote(const std::string& value) {
  std::string out = "\"";
  size_t backslashes = 0;
  for (char ch : value) {
    if (ch == '\\') {
      ++backslashes;
      continue;
    }
    if (ch == '"') {
      out.append(backslashes * 2 + 1, '\\');
      out.push_back('"');
    } else {
      out.append(backslashes, '\\');
      out.push_back(ch);
    }
    backslashes = 0;
  }
  out.append(backslashes * 2, '\\');
  out.push_back('"');
  return out;
}

bool ReadRegistryString(HKEY root, const std::wstring& path,
                        const std::wstring& name, std::wstring* out) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(root, path.c_str(), 0, KEY_READ, &key) != ERROR_SUCCESS) {
    return false;
  }
  wchar_t buffer[512] = {0};
  DWORD size = sizeof(buffer);
  DWORD type = 0;
  LSTATUS status = RegQueryValueExW(key, name.c_str(), nullptr, &type,
                                    reinterpret_cast<LPBYTE>(buffer), &size);
  RegCloseKey(key);
  if (status != ERROR_SUCCESS || (type != REG_SZ && type != REG_EXPAND_SZ)) {
    return false;
  }
  const size_t max_chars =
      std::min<size_t>(size / sizeof(wchar_t), sizeof(buffer) / sizeof(wchar_t));
  const size_t actual_chars =
      static_cast<size_t>(std::find(buffer, buffer + max_chars, L'\0') - buffer);
  out->assign(buffer, actual_chars);
  return true;
}

bool ReadRegistryDword(HKEY root, const std::wstring& path,
                       const std::wstring& name, DWORD* out) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(root, path.c_str(), 0, KEY_READ, &key) != ERROR_SUCCESS) {
    return false;
  }
  DWORD value = 0;
  DWORD size = sizeof(value);
  DWORD type = 0;
  LSTATUS status = RegQueryValueExW(key, name.c_str(), nullptr, &type,
                                    reinterpret_cast<LPBYTE>(&value), &size);
  RegCloseKey(key);
  if (status != ERROR_SUCCESS || type != REG_DWORD) {
    return false;
  }
  *out = value;
  return true;
}

bool WriteRegistryString(HKEY root, const std::wstring& path,
                         const std::wstring& name, const std::wstring& value) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(root, path.c_str(), 0, nullptr, 0, KEY_WRITE, nullptr,
                      &key, nullptr) != ERROR_SUCCESS) {
    return false;
  }
  LSTATUS status = RegSetValueExW(
      key, name.c_str(), 0, REG_SZ,
      reinterpret_cast<const BYTE*>(value.c_str()),
      static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
  RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

bool DeleteRegistryValue(HKEY root, const std::wstring& path,
                         const std::wstring& name) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(root, path.c_str(), 0, KEY_WRITE, &key) != ERROR_SUCCESS) {
    return false;
  }
  LSTATUS status = RegDeleteValueW(key, name.c_str());
  RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

std::wstring ExePathW() {
  wchar_t buffer[MAX_PATH * 2] = {0};
  DWORD size = GetModuleFileNameW(nullptr, buffer, MAX_PATH * 2);
  if (size == 0 || size >= MAX_PATH * 2) return std::wstring();
  return std::wstring(buffer, size);
}

std::string ExtractFileName(const std::string& path) {
  size_t slash = path.find_last_of("\\/");
  if (slash == std::string::npos) return path;
  return path.substr(slash + 1);
}

std::string ToLowerAscii(std::string value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](unsigned char c) { return static_cast<char>(::tolower(c)); });
  return value;
}

bool ContainsInsensitive(const std::string& haystack, const std::string& needle) {
  if (needle.empty()) return false;
  return ToLowerAscii(haystack).find(ToLowerAscii(needle)) != std::string::npos;
}

const char* kForeignCores[] = {
    "xray.exe",
    "sing-box.exe",
    "v2ray.exe",
    "mihomo.exe",
    "clash.exe",
    "clash-meta.exe",
    "clash-verge.exe",
    "clash verge.exe",
    "clash for windows.exe",
    "clash-nyanpasu.exe",
    "mihomo-party.exe",
    "flclash.exe",
    "flclashcore.exe",
    "sparkle.exe",
    "wireguard.exe",
    "amneziawg.exe",
    "amneziavpn.exe",
    "amneziavpn-service.exe",
    "awg.exe",
    "mieru.exe",
    "openvpn.exe",
    "openvpn-gui.exe",
    "openvpnconnect.exe",
    "ovpnhelper_service.exe",
    "shadowsocks.exe",
    "shadowsocksr-dotnet4.0.exe",
    "ss-local.exe",
    "trojan.exe",
    "hysteria.exe",
    "naive.exe",
    "tun2socks.exe",
    "warp-svc.exe",
    "cloudflare warp.exe",
    "warp-taskbar.exe",
    "nekoray.exe",
    "nekobox.exe",
    "nekobox_core.exe",
    "v2rayn.exe",
    "v2rayu.exe",
    "qv2ray.exe",
    "matsuri.exe",
    "winxray.exe",
    "invisiblemanxrayclient.exe",
    "v2box.exe",
    "karing.exe",
    "karingservice.exe",
    "happ.exe",
    "mahsa.exe",
    "mahsang.exe",
    "shadowrocket.exe",
    "outline.exe",
    "outline-client.exe",
    "psiphon.exe",
    "psiphon3.exe",
    "psiphon-tunnel-core.exe",
    "hiddify.exe",
    "hiddifynext.exe",
    "hiddify-next.exe",
    "hiddify desktop.exe",
    "hiddifycli.exe",
    "hiddifycore.exe",
    "protonvpn.exe",
    "protonvpnservice.exe",
    "protonvpn.client.exe",
    "nordvpn.exe",
    "nordvpn-service.exe",
    "expressvpn.exe",
    "expressvpnd.exe",
    "expressvpn.appservice.exe",
    "surfshark.exe",
    "surfsharkservice.exe",
    "windscribe.exe",
    "windscribeservice.exe",
    "mullvad-vpn.exe",
    "mullvad-daemon.exe",
    "lantern.exe",
    "sstap.exe",
    "hotspotshield.exe",
    "hsswd.exe",
    "urbanvpn.exe",
    "betternet.exe",
    "adguardvpn.exe",
    "adguardvpn_svc.exe",
    "cyberghost.exe",
    "pia-client.exe",
    "pia-service.exe",
    "privado.exe",
    "tailscaled.exe",
    "tailscale-ipn.exe",
    "zerotier_desktop_ui.exe",
    "zerotier-one_x64.exe",
    "vpnclient_x64.exe",
    "tor.exe",
    "jumpjump.exe",
};

std::string NormalizeDirLower(std::string path) {
  std::string lower = ToLowerAscii(std::move(path));
  for (char& ch : lower) {
    if (ch == '/') ch = '\\';
  }
  while (lower.size() > 3 && lower.back() == '\\') {
    lower.pop_back();
  }
  return lower;
}

std::string DirOfPathLower(const std::string& path) {
  std::string norm = NormalizeDirLower(path);
  size_t slash = norm.find_last_of('\\');
  if (slash == std::string::npos) return std::string();
  return norm.substr(0, slash);
}

bool StartsWithDirLower(const std::string& full_lower,
                        const std::string& dir_lower) {
  if (full_lower.empty() || dir_lower.empty()) return false;
  if (full_lower.rfind(dir_lower, 0) != 0) return false;
  return full_lower.size() == dir_lower.size() ||
         full_lower[dir_lower.size()] == '\\';
}

std::vector<std::string> CollectUmbrellaExcludeDirsLower(
    const std::vector<std::string>& extra_exclude_dirs) {
  std::vector<std::string> dirs;
  const std::string self_dir = DirOfPathLower(ToUtf8(ExePathW()));
  if (!self_dir.empty()) dirs.push_back(self_dir);

  wchar_t pd_buf[MAX_PATH * 2] = {0};
  DWORD pd_len = GetEnvironmentVariableW(L"ProgramData", pd_buf, MAX_PATH * 2);
  if (pd_len > 0 && pd_len < MAX_PATH * 2) {
    dirs.push_back(NormalizeDirLower(ToUtf8(std::wstring(pd_buf, pd_len)) +
                                     "\\Umbrella"));
  }
  wchar_t lad_buf[MAX_PATH * 2] = {0};
  DWORD lad_len =
      GetEnvironmentVariableW(L"LOCALAPPDATA", lad_buf, MAX_PATH * 2);
  if (lad_len > 0 && lad_len < MAX_PATH * 2) {
    dirs.push_back(NormalizeDirLower(ToUtf8(std::wstring(lad_buf, lad_len)) +
                                     "\\Umbrella"));
  }
  wchar_t ad_buf[MAX_PATH * 2] = {0};
  DWORD ad_len = GetEnvironmentVariableW(L"APPDATA", ad_buf, MAX_PATH * 2);
  if (ad_len > 0 && ad_len < MAX_PATH * 2) {
    dirs.push_back(NormalizeDirLower(ToUtf8(std::wstring(ad_buf, ad_len)) +
                                     "\\Umbrella"));
  }
  for (const std::string& extra : extra_exclude_dirs) {
    const std::string norm = NormalizeDirLower(extra);
    if (!norm.empty()) dirs.push_back(norm);
  }
  return dirs;
}

bool IsForeignVpnExeMatch(const std::string& lower_exe,
                          const std::string& full_lower,
                          const std::string& win_dir_lower,
                          const std::vector<std::string>& umbrella_dirs_lower,
                          const std::unordered_set<std::string>& exact_targets) {
  if (lower_exe.empty()) return false;
  if (lower_exe.rfind("umbrella", 0) == 0) return false;
  for (const std::string& udir : umbrella_dirs_lower) {
    if (StartsWithDirLower(full_lower, udir)) {
      return false;
    }
  }
  if (!win_dir_lower.empty() && StartsWithDirLower(full_lower, win_dir_lower)) {
    return false;
  }
  if (exact_targets.count(lower_exe) > 0) return true;

  static const char* kProtectedApps[] = {
      "chrome.exe",   "msedge.exe",   "firefox.exe", "brave.exe",
      "opera.exe",    "vivaldi.exe",  "telegram.exe", "discord.exe",
      "explorer.exe", "code.exe",     "devenv.exe",   "powershell.exe",
      "pwsh.exe",     "cmd.exe",      "conhost.exe",
  };
  for (const char* safe_app : kProtectedApps) {
    if (lower_exe == safe_app) return false;
  }

  static const char* kForeignSubstrings[] = {
      "v2rayn",        "nekobox",       "nekoray",       "hiddify",
      "clash verge",   "clash-verge",   "clash for windows",
      "clash-nyanpasu","flclash",       "mihomo",        "psiphon",
      "wireguard",     "amnezia",       "openvpn",       "surfshark",
      "nordvpn",       "expressvpn",    "protonvpn",     "windscribe",
      "mullvad",       "hotspotshield", "cyberghost",    "adguardvpn",
      "karing",        "v2box",         "shadowrocket",  "tunnelbear",
      "pia-client",    "tailscale-ipn", "tailscaled",    "warp-svc",
      "cloudflare warp", "jumpjump",
  };
  for (const char* sub : kForeignSubstrings) {
    if (lower_exe.find(sub) != std::string::npos) {
      return true;
    }
  }
  return false;
}

const char* kOwnedCores[] = {
    "umbrellacli.exe",
    "umbrellacoreengine.exe",
    "umbrellaadmin.exe",
    "hiddifycli.exe",
    "hiddifycore.exe",
};

bool IsOwnedCoreExe(const std::string& exe) {
  const std::string base = ToLowerAscii(ExtractFileName(exe));
  for (const char* name : kOwnedCores) {
    if (base == name) return true;
  }
  return false;
}

BOOL CALLBACK CloseUmbrellaCliWindowsProc(HWND hwnd, LPARAM /*param*/) {
  if (!IsWindow(hwnd)) return TRUE;
  wchar_t cls[64] = {0};
  const int cls_len = GetClassNameW(hwnd, cls, 63);
  if (cls_len <= 0) return TRUE;
  if (wcscmp(cls, L"ConsoleWindowClass") != 0 &&
      wcscmp(cls, L"CASCADIA_HOSTING_WINDOW_CLASS") != 0 &&
      wcscmp(cls, L"PseudoConsoleWindow") != 0) {
    return TRUE;
  }
  wchar_t title[128] = {0};
  DWORD_PTR copied = 0;
  if (SendMessageTimeoutW(hwnd, WM_GETTEXT, 127,
                          reinterpret_cast<LPARAM>(title),
                          SMTO_ABORTIFHUNG | SMTO_BLOCK, 15, &copied) != 0 &&
      copied > 0 && wcsncmp(title, L"Umbrella CLI", 12) == 0) {
    PostMessageW(hwnd, WM_CLOSE, 0, 0);
  }
  return TRUE;
}

}  // namespace

SystemOps& SystemOps::Instance() {
  static SystemOps instance;
  return instance;
}

bool SystemOps::IsElevated() {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return false;
  TOKEN_ELEVATION elevation = {0};
  DWORD size = sizeof(elevation);
  bool elevated = false;
  if (GetTokenInformation(token, TokenElevation, &elevation, size, &size)) {
    elevated = elevation.TokenIsElevated != 0;
  }
  CloseHandle(token);
  return elevated;
}

bool SystemOps::RunElevated(const std::string& exe, const std::string& args) {
  const bool is_core = IsOwnedCoreExe(exe);
  if (is_core) {
    const std::wstring self_pid = std::to_wstring(GetCurrentProcessId());
    SetEnvironmentVariableW(L"UMBRELLA_OWNER_PID", self_pid.c_str());
  } else {
    SetEnvironmentVariableW(L"UMBRELLA_OWNER_PID", nullptr);
  }
  std::wstring file = ToWide(exe);
  std::wstring parameters = ToWide(args);
  std::wstring work_dir;
  const size_t slash = file.find_last_of(L"\\/");
  if (slash != std::wstring::npos && slash > 0) {
    work_dir = file.substr(0, slash);
  }
  if (!is_core && IsElevated() && !file.empty()) {
    std::wstring cmdline = L"\"" + file + L"\"";
    if (!parameters.empty()) {
      cmdline += L" ";
      cmdline += parameters;
    }
    STARTUPINFOW si = {0};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_SHOWNORMAL;
    PROCESS_INFORMATION pi = {0};
    const DWORD flags = DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP |
                        CREATE_BREAKAWAY_FROM_JOB | CREATE_UNICODE_ENVIRONMENT;
    BOOL started = CreateProcessW(
        file.c_str(), cmdline.data(), nullptr, nullptr, FALSE, flags, nullptr,
        work_dir.empty() ? nullptr : work_dir.c_str(), &si, &pi);
    if (!started && GetLastError() == ERROR_ACCESS_DENIED) {
      started = CreateProcessW(
          file.c_str(), cmdline.data(), nullptr, nullptr, FALSE,
          DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP |
              CREATE_UNICODE_ENVIRONMENT,
          nullptr, work_dir.empty() ? nullptr : work_dir.c_str(), &si, &pi);
    }
    if (started) {
      WaitForInputIdle(pi.hProcess, 1500);
      if (pi.hThread) CloseHandle(pi.hThread);
      if (pi.hProcess) CloseHandle(pi.hProcess);
      SetEnvironmentVariableW(L"UMBRELLA_OWNER_PID", nullptr);
      return true;
    }
  }

  SHELLEXECUTEINFOW info = {0};
  info.cbSize = sizeof(info);
  info.fMask = SEE_MASK_NOCLOSEPROCESS | (is_core ? SEE_MASK_FLAG_NO_UI : 0);
  info.lpVerb = L"runas";
  info.lpFile = file.c_str();
  info.lpParameters = parameters.empty() ? nullptr : parameters.c_str();
  info.lpDirectory = work_dir.empty() ? nullptr : work_dir.c_str();
  info.nShow = SW_SHOWNORMAL;
  const BOOL ok = ShellExecuteExW(&info);
  SetEnvironmentVariableW(L"UMBRELLA_OWNER_PID", nullptr);
  if (!ok) return false;
  if (is_core) {
    shutdown_clean_.store(false, std::memory_order_release);
  }
  if (info.hProcess) {
    if (!is_core) {
      WaitForInputIdle(info.hProcess, 1500);
    }
    CloseHandle(info.hProcess);
  }
  return true;
}

bool SystemOps::RelaunchElevated(const std::string& extra_args) {
  std::wstring exe = ExePathW();
  if (exe.empty()) return false;
  std::string args = extra_args;
  if (args.find("--elevated") == std::string::npos) {
    if (!args.empty()) args += " ";
    args += "--elevated";
  }
  return RunElevated(ToUtf8(exe), args);
}

std::string SystemOps::ExecutablePath() { return ToUtf8(ExePathW()); }

std::string SystemOps::LocalIpv4() {
  ULONG flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
                GAA_FLAG_SKIP_DNS_SERVER;
  ULONG size = 16384;
  std::vector<BYTE> buffer;
  IP_ADAPTER_ADDRESSES* addresses = nullptr;
  for (int attempt = 0; attempt < 3; ++attempt) {
    buffer.assign(size, 0);
    addresses = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
    ULONG res = GetAdaptersAddresses(AF_INET, flags, nullptr, addresses, &size);
    if (res == NO_ERROR) break;
    addresses = nullptr;
    if (res != ERROR_BUFFER_OVERFLOW) return std::string();
  }
  if (addresses == nullptr) return std::string();

  for (auto* adapter = addresses; adapter != nullptr; adapter = adapter->Next) {
    if (adapter->OperStatus != IfOperStatusUp) continue;
    if (adapter->IfType == IF_TYPE_SOFTWARE_LOOPBACK) continue;
    for (auto* unicast = adapter->FirstUnicastAddress; unicast != nullptr;
         unicast = unicast->Next) {
      if (unicast->Address.lpSockaddr == nullptr) continue;
      if (unicast->Address.lpSockaddr->sa_family != AF_INET) continue;
      auto* ipv4 =
          reinterpret_cast<sockaddr_in*>(unicast->Address.lpSockaddr);
      if ((ntohl(ipv4->sin_addr.s_addr) & 0xFFFFFFF0u) == 0xAC130000u) {
        continue;
      }
      char text[INET_ADDRSTRLEN] = {0};
      if (inet_ntop(AF_INET, &ipv4->sin_addr, text, sizeof(text)) == nullptr) {
        continue;
      }
      if (strncmp(text, "169.254.", 8) == 0) continue;
      return std::string(text);
    }
  }
  return std::string();
}

std::string SystemOps::DefaultAdapterName() {
  ULONG flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
                GAA_FLAG_SKIP_DNS_SERVER;
  ULONG size = 16384;
  std::vector<BYTE> buffer;
  IP_ADAPTER_ADDRESSES* addresses = nullptr;
  for (int attempt = 0; attempt < 3; ++attempt) {
    buffer.assign(size, 0);
    addresses = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
    ULONG res = GetAdaptersAddresses(AF_INET, flags, nullptr, addresses, &size);
    if (res == NO_ERROR) break;
    addresses = nullptr;
    if (res != ERROR_BUFFER_OVERFLOW) return std::string();
  }
  if (addresses == nullptr) return std::string();

  for (auto* adapter = addresses; adapter != nullptr; adapter = adapter->Next) {
    if (adapter->OperStatus != IfOperStatusUp) continue;
    if (adapter->IfType == IF_TYPE_SOFTWARE_LOOPBACK) continue;
    bool has_physical_ipv4 = false;
    for (auto* unicast = adapter->FirstUnicastAddress; unicast != nullptr;
         unicast = unicast->Next) {
      if (unicast->Address.lpSockaddr == nullptr) continue;
      if (unicast->Address.lpSockaddr->sa_family != AF_INET) continue;
      auto* ipv4 =
          reinterpret_cast<sockaddr_in*>(unicast->Address.lpSockaddr);
      if ((ntohl(ipv4->sin_addr.s_addr) & 0xFFFFFFF0u) == 0xAC130000u) {
        continue;
      }
      char text[INET_ADDRSTRLEN] = {0};
      if (inet_ntop(AF_INET, &ipv4->sin_addr, text, sizeof(text)) == nullptr) {
        continue;
      }
      if (strncmp(text, "169.254.", 8) == 0) continue;
      has_physical_ipv4 = true;
      break;
    }
    if (!has_physical_ipv4) continue;
    return ToUtf8(adapter->FriendlyName);
  }
  return std::string();
}

std::string SystemOps::DefaultAdapterMac() {
  ULONG flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
                GAA_FLAG_SKIP_DNS_SERVER;
  ULONG size = 16384;
  std::vector<BYTE> buffer;
  IP_ADAPTER_ADDRESSES* addresses = nullptr;
  for (int attempt = 0; attempt < 3; ++attempt) {
    buffer.assign(size, 0);
    addresses = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
    ULONG res = GetAdaptersAddresses(AF_INET, flags, nullptr, addresses, &size);
    if (res == NO_ERROR) break;
    addresses = nullptr;
    if (res != ERROR_BUFFER_OVERFLOW) return std::string();
  }
  if (addresses == nullptr) return std::string();

  std::string fallback_mac;
  for (auto* adapter = addresses; adapter != nullptr; adapter = adapter->Next) {
    if (adapter->OperStatus != IfOperStatusUp) continue;
    if (adapter->IfType == IF_TYPE_SOFTWARE_LOOPBACK ||
        adapter->IfType == IF_TYPE_TUNNEL) continue;
    if (adapter->PhysicalAddressLength < 6) continue;
    char text[32] = {0};
    snprintf(text, sizeof(text), "%02X:%02X:%02X:%02X:%02X:%02X",
             adapter->PhysicalAddress[0], adapter->PhysicalAddress[1],
             adapter->PhysicalAddress[2], adapter->PhysicalAddress[3],
             adapter->PhysicalAddress[4], adapter->PhysicalAddress[5]);
    bool has_physical_ipv4 = false;
    for (auto* unicast = adapter->FirstUnicastAddress; unicast != nullptr;
         unicast = unicast->Next) {
      if (unicast->Address.lpSockaddr == nullptr) continue;
      if (unicast->Address.lpSockaddr->sa_family != AF_INET) continue;
      auto* ipv4 =
          reinterpret_cast<sockaddr_in*>(unicast->Address.lpSockaddr);
      if ((ntohl(ipv4->sin_addr.s_addr) & 0xFFFFFFF0u) == 0xAC130000u) {
        continue;
      }
      char ip_text[INET_ADDRSTRLEN] = {0};
      if (inet_ntop(AF_INET, &ipv4->sin_addr, ip_text, sizeof(ip_text)) ==
          nullptr) {
        continue;
      }
      if (strncmp(ip_text, "169.254.", 8) == 0) continue;
      has_physical_ipv4 = true;
      break;
    }
    if (has_physical_ipv4) {
      return std::string(text);
    }
    if (fallback_mac.empty()) {
      fallback_mac = std::string(text);
    }
  }
  return fallback_mac;
}

DeviceInfo SystemOps::CollectDeviceInfo() {
  DeviceInfo info;
  wchar_t name[MAX_COMPUTERNAME_LENGTH + 1] = {0};
  DWORD name_size = MAX_COMPUTERNAME_LENGTH + 1;
  if (GetComputerNameW(name, &name_size)) info.hostname = ToUtf8(name);

  wchar_t user[256] = {0};
  DWORD user_size = 256;
  if (GetUserNameW(user, &user_size)) info.username = ToUtf8(user);

  DWORD major_ver = 0;
  std::wstring build_str;
  const bool has_major = ReadRegistryDword(
      HKEY_LOCAL_MACHINE,
      L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion",
      L"CurrentMajorVersionNumber", &major_ver);
  const bool has_build = ReadRegistryString(
      HKEY_LOCAL_MACHINE,
      L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion",
      L"CurrentBuildNumber", &build_str);
  if (has_build && !build_str.empty()) {
    const int build_num = static_cast<int>(wcstol(build_str.c_str(), nullptr, 10));
    if (build_num > 0) {
      info.os_build = build_num;
      const int raw_major = has_major ? static_cast<int>(major_ver) : 10;
      const int display_major =
          (raw_major == 10 && build_num >= 22000) ? 11 : raw_major;
      std::ostringstream os;
      os << "Windows " << display_major << " (build " << build_num << ")";
      info.os = os.str();
    }
  }

  std::wstring edition_id;
  if (ReadRegistryString(HKEY_LOCAL_MACHINE,
                         L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion",
                         L"EditionID", &edition_id)) {
    info.os_edition = ToUtf8(edition_id);
  }
  std::wstring display_ver;
  if (ReadRegistryString(HKEY_LOCAL_MACHINE,
                         L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion",
                         L"DisplayVersion", &display_ver)) {
    info.os_display_version = ToUtf8(display_ver);
  }

  SYSTEM_INFO system_info;
  GetNativeSystemInfo(&system_info);
  info.cpu_cores = static_cast<int>(system_info.dwNumberOfProcessors);
  switch (system_info.wProcessorArchitecture) {
    case PROCESSOR_ARCHITECTURE_AMD64:
      info.arch = "x64";
      break;
    case PROCESSOR_ARCHITECTURE_ARM64:
      info.arch = "arm64";
      break;
    case PROCESSOR_ARCHITECTURE_INTEL:
      info.arch = "x86";
      break;
    default:
      info.arch = "unknown";
      break;
  }

  std::wstring machine_guid;
  if (ReadRegistryString(HKEY_LOCAL_MACHINE,
                         L"SOFTWARE\\Microsoft\\Cryptography", L"MachineGuid",
                         &machine_guid)) {
    info.machine_id = ToUtf8(machine_guid);
  }
  std::wstring cpu;
  if (ReadRegistryString(HKEY_LOCAL_MACHINE,
                         L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0",
                         L"ProcessorNameString", &cpu)) {
    info.cpu = ToUtf8(cpu);
  }
  MEMORYSTATUSEX mem_status = {0};
  mem_status.dwLength = sizeof(mem_status);
  if (GlobalMemoryStatusEx(&mem_status)) {
    const uint64_t total_mb = mem_status.ullTotalPhys / (1024ULL * 1024ULL);
    const uint64_t avail_mb = mem_status.ullAvailPhys / (1024ULL * 1024ULL);
    info.ram_total_mb = static_cast<int64_t>(total_mb);
    info.ram_used_mb = static_cast<int64_t>(
        total_mb > avail_mb ? (total_mb - avail_mb) : 0ULL);
    info.ram_load_percent = static_cast<int>(mem_status.dwMemoryLoad);
  }

  wchar_t sys_dir[MAX_PATH] = {0};
  UINT sys_len = GetSystemDirectoryW(sys_dir, MAX_PATH);
  std::wstring root_drive = L"C:\\";
  if (sys_len >= 3 && sys_dir[1] == L':') {
    root_drive.assign(sys_dir, 3);
  }
  ULARGE_INTEGER free_avail = {0};
  ULARGE_INTEGER total_bytes = {0};
  ULARGE_INTEGER total_free = {0};
  if (GetDiskFreeSpaceExW(root_drive.c_str(), &free_avail, &total_bytes,
                          &total_free)) {
    info.disk_total_mb =
        static_cast<int64_t>(total_bytes.QuadPart / (1024ULL * 1024ULL));
    info.disk_free_mb =
        static_cast<int64_t>(total_free.QuadPart / (1024ULL * 1024ULL));
  }

  info.screen_width = GetSystemMetrics(SM_CXSCREEN);
  info.screen_height = GetSystemMetrics(SM_CYSCREEN);

  SYSTEM_POWER_STATUS power = {0};
  if (GetSystemPowerStatus(&power)) {
    const bool no_system_battery = (power.BatteryFlag & 128) != 0 ||
                                   power.BatteryFlag == 255;
    info.has_battery = !no_system_battery;
    if (power.BatteryLifePercent <= 100) {
      info.battery_percent = static_cast<int>(power.BatteryLifePercent);
    }
    info.power_plugged = (power.ACLineStatus == 1) || !info.has_battery;
  }

  info.uptime_seconds = static_cast<int64_t>(GetTickCount64() / 1000ULL);
  info.adapter_name = DefaultAdapterName();
  info.local_ip = LocalIpv4();
  info.adapter_mac = DefaultAdapterMac();
  info.elevated = IsElevated();
  return info;
}

bool SystemOps::Resolves(const std::string& host) {
  WSADATA data;
  if (WSAStartup(MAKEWORD(2, 2), &data) != 0) return false;
  addrinfo hints = {0};
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  addrinfo* result = nullptr;
  bool ok = getaddrinfo(host.c_str(), nullptr, &hints, &result) == 0 &&
            result != nullptr;
  if (result != nullptr) freeaddrinfo(result);
  WSACleanup();
  return ok;
}

int SystemOps::PingHost(const std::string& host, int timeout_ms) {
  timeout_ms = std::clamp(timeout_ms, 50, 30000);
  WSADATA data;
  if (WSAStartup(MAKEWORD(2, 2), &data) != 0) return -1;
  addrinfo hints = {0};
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  addrinfo* result = nullptr;
  int latency = -1;
  if (getaddrinfo(host.c_str(), nullptr, &hints, &result) == 0 &&
      result != nullptr) {
    auto* address = reinterpret_cast<sockaddr_in*>(result->ai_addr);
    IPAddr destination = address->sin_addr.s_addr;
    HANDLE icmp = IcmpCreateFile();
    if (icmp != INVALID_HANDLE_VALUE) {
      char payload[16] = "umbrella";
      DWORD reply_size = sizeof(ICMP_ECHO_REPLY) + sizeof(payload) + 8;
      std::vector<BYTE> reply(reply_size);
      DWORD count = IcmpSendEcho(icmp, destination, payload,
                                 static_cast<WORD>(sizeof(payload)), nullptr,
                                 reply.data(), reply_size,
                                 static_cast<DWORD>(timeout_ms));
      if (count > 0) {
        auto* echo = reinterpret_cast<ICMP_ECHO_REPLY*>(reply.data());
        if (echo->Status == IP_SUCCESS) {
          latency = static_cast<int>(echo->RoundTripTime);
        }
      }
      IcmpCloseHandle(icmp);
    }
    freeaddrinfo(result);
  }
  WSACleanup();
  return latency;
}

int SystemOps::TcpPing(const std::string& host, int port, int timeout_ms) {
  if (port <= 0 || port > 65535) return -1;
  timeout_ms = std::clamp(timeout_ms, 50, 30000);
  WSADATA data;
  if (WSAStartup(MAKEWORD(2, 2), &data) != 0) return -1;
  addrinfo hints = {0};
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_protocol = IPPROTO_TCP;
  addrinfo* result = nullptr;
  int elapsed = -1;
  if (getaddrinfo(host.c_str(), std::to_string(port).c_str(), &hints, &result) ==
          0 &&
      result != nullptr) {
    SOCKET sock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (sock != INVALID_SOCKET) {
      u_long non_blocking = 1;
      ioctlsocket(sock, FIONBIO, &non_blocking);
      ULONGLONG start = GetTickCount64();
      int connected = connect(sock, result->ai_addr,
                              static_cast<int>(result->ai_addrlen));
      bool ok = connected == 0;
      if (!ok && WSAGetLastError() == WSAEWOULDBLOCK) {
        fd_set write_set;
        FD_ZERO(&write_set);
        FD_SET(sock, &write_set);
        timeval timeout;
        timeout.tv_sec = timeout_ms / 1000;
        timeout.tv_usec = (timeout_ms % 1000) * 1000;
        int selected = select(0, nullptr, &write_set, nullptr, &timeout);
        if (selected > 0) {
          int error = 0;
          int length = sizeof(error);
          ok = getsockopt(sock, SOL_SOCKET, SO_ERROR,
                          reinterpret_cast<char*>(&error), &length) == 0 &&
               error == 0;
        }
      }
      if (ok) {
        elapsed = static_cast<int>(GetTickCount64() - start);
      }
      closesocket(sock);
    }
    freeaddrinfo(result);
  }
  WSACleanup();
  return elapsed;
}

bool SystemOps::RunAndWait(const std::wstring& command_line) {
  STARTUPINFOW startup = {0};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESHOWWINDOW;
  startup.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION process = {0};
  std::wstring buffer = command_line;
  if (!CreateProcessW(nullptr, buffer.data(), nullptr, nullptr, FALSE,
                      CREATE_NO_WINDOW, nullptr, nullptr, &startup, &process)) {
    return false;
  }
  if (WaitForSingleObject(process.hProcess, 15000) == WAIT_TIMEOUT) {
    TerminateProcess(process.hProcess, 1);
    WaitForSingleObject(process.hProcess, 2000);
  }
  DWORD exit_code = 1;
  GetExitCodeProcess(process.hProcess, &exit_code);
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return exit_code == 0;
}

int SystemOps::Spawn(const std::string& exe, const std::string& args,
                     const std::string& work_dir, bool hidden,
                     const std::string& log_path) {
  last_spawn_error_ = 0;
  if (exe.empty()) {
    last_spawn_error_ = ERROR_INVALID_PARAMETER;
    return -1;
  }
  std::wstring wexe = ToWide(exe);
  std::wstring wargs = ToWide(args);
  std::wstring command_line = ToWide(Quote(exe));
  if (!args.empty()) {
    command_line += L" ";
    command_line += wargs;
  }
  STARTUPINFOW startup = {0};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESHOWWINDOW;
  startup.wShowWindow = hidden ? SW_HIDE : SW_SHOWNORMAL;

  HANDLE log = INVALID_HANDLE_VALUE;
  if (!log_path.empty()) {
    SECURITY_ATTRIBUTES security = {0};
    security.nLength = sizeof(security);
    security.bInheritHandle = TRUE;
    std::wstring wlog = ToWide(log_path);
    log = CreateFileW(wlog.c_str(), FILE_APPEND_DATA,
                      FILE_SHARE_READ | FILE_SHARE_WRITE, &security,
                      OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (log != INVALID_HANDLE_VALUE) {
      startup.dwFlags |= STARTF_USESTDHANDLES;
      startup.hStdOutput = log;
      startup.hStdError = log;
      startup.hStdInput = nullptr;
    }
  }

  const bool is_core = IsOwnedCoreExe(exe);
  if (is_core) {
    const std::wstring self_pid = std::to_wstring(GetCurrentProcessId());
    SetEnvironmentVariableW(L"UMBRELLA_OWNER_PID", self_pid.c_str());
  } else {
    SetEnvironmentVariableW(L"UMBRELLA_OWNER_PID", nullptr);
  }

  PROCESS_INFORMATION process = {0};
  std::wstring wdir = ToWide(work_dir);
  std::wstring buffer = command_line;
  DWORD flags = CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT;
  if (hidden) {
    flags |= CREATE_NO_WINDOW;
  }
  BOOL started = CreateProcessW(
      wexe.empty() ? nullptr : wexe.c_str(), buffer.data(), nullptr, nullptr,
      log != INVALID_HANDLE_VALUE ? TRUE : FALSE, flags, nullptr,
      work_dir.empty() ? nullptr : wdir.c_str(), &startup, &process);
  SetEnvironmentVariableW(L"UMBRELLA_OWNER_PID", nullptr);
  if (log != INVALID_HANDLE_VALUE) CloseHandle(log);
  if (!started) {
    last_spawn_error_ = GetLastError();
    return -1;
  }
  int pid = static_cast<int>(process.dwProcessId);
  if (is_core) {
    shutdown_clean_.store(false, std::memory_order_release);
    std::lock_guard<std::mutex> lock(mutex_);
    HANDLE job = EnsureCoreJobLocked();
    if (job != nullptr) {
      AssignProcessToJobObject(job, process.hProcess);
    }
  }
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return pid;
}

HANDLE SystemOps::EnsureCoreJobLocked() {
  if (core_job_ != nullptr) return core_job_;
  HANDLE job = CreateJobObjectW(nullptr, nullptr);
  if (job == nullptr) return nullptr;
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION info = {};
  info.BasicLimitInformation.LimitFlags =
      JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_BREAKAWAY_OK;
  if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &info,
                               sizeof(info))) {
    CloseHandle(job);
    return nullptr;
  }
  core_job_ = job;
  return core_job_;
}

bool SystemOps::AttachCoreJob(int pid) {
  if (pid <= 0 || static_cast<DWORD>(pid) == GetCurrentProcessId()) {
    return false;
  }
  HANDLE process = OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE, FALSE,
                               static_cast<DWORD>(pid));
  if (process == nullptr) return false;
  bool attached = false;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    HANDLE job = EnsureCoreJobLocked();
    if (job != nullptr) {
      attached = AssignProcessToJobObject(job, process) != 0;
    }
  }
  if (attached) {
    shutdown_clean_.store(false, std::memory_order_release);
  }
  CloseHandle(process);
  return attached;
}

int SystemOps::KillOwnedCoreTreeSinglePass() {
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return 0;

  const DWORD self_pid = GetCurrentProcessId();
  std::unordered_map<DWORD, std::vector<DWORD>> children;
  std::vector<DWORD> queue;
  std::unordered_set<DWORD> targets;

  PROCESSENTRY32W entry = {};
  entry.dwSize = sizeof(entry);
  if (Process32FirstW(snapshot, &entry)) {
    do {
      const DWORD pid = entry.th32ProcessID;
      if (pid == 0) continue;
      children[entry.th32ParentProcessID].push_back(pid);
      if (pid == self_pid) continue;
      const std::string name = ToLowerAscii(ToUtf8(entry.szExeFile));
      for (const char* owned : kOwnedCores) {
        if (name == owned) {
          if (name.rfind("umbrella", 0) != 0) {
            const std::string full_lower =
                NormalizeDirLower(ProcessPathOf(static_cast<int>(pid)));
            if (!full_lower.empty()) {
              bool inside = false;
              for (const std::string& dir :
                   CollectUmbrellaExcludeDirsLower({})) {
                if (StartsWithDirLower(full_lower, dir)) {
                  inside = true;
                  break;
                }
              }
              if (!inside) break;
            }
          }
          if (targets.insert(pid).second) {
            queue.push_back(pid);
          }
          break;
        }
      }
    } while (Process32NextW(snapshot, &entry));
  }
  CloseHandle(snapshot);

  for (size_t i = 0; i < queue.size(); ++i) {
    auto it = children.find(queue[i]);
    if (it == children.end()) continue;
    for (DWORD child : it->second) {
      if (child != 0 && child != self_pid && targets.insert(child).second) {
        queue.push_back(child);
      }
    }
  }

  int killed = 0;
  for (DWORD pid : queue) {
    HANDLE proc = OpenProcess(PROCESS_TERMINATE, FALSE, pid);
    if (proc == nullptr) continue;
    if (TerminateProcess(proc, 0) != FALSE) {
      ++killed;
    }
    CloseHandle(proc);
  }
  return killed;
}

void SystemOps::NotifyProxySettingsChangedFast() {
  INTERNET_PER_CONN_OPTION_LISTW list = {};
  INTERNET_PER_CONN_OPTIONW option = {};
  option.dwOption = INTERNET_PER_CONN_FLAGS;
  option.Value.dwValue = PROXY_TYPE_DIRECT;
  list.dwSize = sizeof(list);
  list.pszConnection = nullptr;
  list.dwOptionCount = 1;
  list.pOptions = &option;
  InternetSetOptionW(nullptr, INTERNET_OPTION_PER_CONNECTION_OPTION, &list,
                     sizeof(list));
  SendNotifyMessageW(
      HWND_BROADCAST, WM_SETTINGCHANGE, 0,
      reinterpret_cast<LPARAM>(
          L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings"));
}

namespace {
bool ContainsWideInsensitive(const wchar_t* haystack, const wchar_t* needle) {
  const size_t needle_len = wcslen(needle);
  if (needle_len == 0) return false;
  for (const wchar_t* p = haystack; *p != L'\0'; ++p) {
    if (_wcsnicmp(p, needle, needle_len) == 0) return true;
  }
  return false;
}
}  // namespace

void SystemOps::ClearLoopbackProxyFast() {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER,
                    L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet "
                    L"Settings",
                    0, KEY_READ | KEY_WRITE, &key) != ERROR_SUCCESS) {
    return;
  }
  DWORD enabled = 0;
  DWORD size = sizeof(enabled);
  DWORD type = 0;
  bool cleared = false;
  if (RegQueryValueExW(key, L"ProxyEnable", nullptr, &type,
                       reinterpret_cast<LPBYTE>(&enabled),
                       &size) == ERROR_SUCCESS &&
      type == REG_DWORD && enabled != 0) {
    wchar_t server[256] = {0};
    DWORD server_size = sizeof(server) - sizeof(wchar_t);
    DWORD server_type = 0;
    if (RegQueryValueExW(key, L"ProxyServer", nullptr, &server_type,
                         reinterpret_cast<LPBYTE>(server),
                         &server_size) == ERROR_SUCCESS &&
        server_type == REG_SZ &&
        (ContainsWideInsensitive(server, L"127.0.0.1:") ||
         ContainsWideInsensitive(server, L"localhost:") ||
         ContainsWideInsensitive(server, L"[::1]:"))) {
      DWORD zero = 0;
      RegSetValueExW(key, L"ProxyEnable", 0, REG_DWORD,
                     reinterpret_cast<const BYTE*>(&zero), sizeof(zero));
      RegDeleteValueW(key, L"ProxyOverride");
      cleared = true;
    }
  }
  RegCloseKey(key);
  if (cleared) {
    NotifyProxySettingsChangedFast();
  }
}

int SystemOps::ShutdownOwnedCores(bool skip_if_clean) {
  if (skip_if_clean && shutdown_clean_.load(std::memory_order_acquire)) {
    ClearLoopbackProxyFast();
    return 0;
  }
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (core_job_ != nullptr) {
      CloseHandle(core_job_);
      core_job_ = nullptr;
    }
  }
  const int killed = KillOwnedCoreTreeSinglePass();
  EnumWindows(CloseUmbrellaCliWindowsProc, 0);
  ClearLoopbackProxyFast();
  shutdown_clean_.store(true, std::memory_order_release);
  return killed;
}

std::string SystemOps::LastSpawnError() const {
  if (last_spawn_error_ == 0) return std::string();
  std::wstring text;
  LPWSTR buffer = nullptr;
  DWORD size = FormatMessageW(
      FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
          FORMAT_MESSAGE_IGNORE_INSERTS,
      nullptr, last_spawn_error_, MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),
      reinterpret_cast<LPWSTR>(&buffer), 0, nullptr);
  if (buffer != nullptr) {
    if (size > 0) text.assign(buffer, size);
    LocalFree(buffer);
  }
  while (!text.empty() && (text.back() == L'\r' || text.back() == L'\n' ||
                           text.back() == L' ')) {
    text.pop_back();
  }
  std::ostringstream out;
  out << last_spawn_error_;
  if (!text.empty()) out << " - " << ToUtf8(text);
  return out.str();
}

std::vector<DWORD> SystemOps::FindProcessIds(const std::string& exe_name) {
  std::vector<DWORD> pids;
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return pids;
  PROCESSENTRY32W entry = {0};
  entry.dwSize = sizeof(entry);
  std::wstring target = ToWide(ToLowerAscii(ExtractFileName(exe_name)));
  if (Process32FirstW(snapshot, &entry)) {
    do {
      std::wstring current = entry.szExeFile;
      std::transform(current.begin(), current.end(), current.begin(),
                     [](wchar_t c) { return static_cast<wchar_t>(::towlower(c)); });
      if (current == target) {
        pids.push_back(entry.th32ProcessID);
      }
    } while (Process32NextW(snapshot, &entry));
  }
  CloseHandle(snapshot);
  return pids;
}

bool SystemOps::KillPid(int pid) {
  if (pid <= 0 || static_cast<DWORD>(pid) == GetCurrentProcessId()) {
    return false;
  }
  const DWORD target = static_cast<DWORD>(pid);
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32W entry = {0};
    entry.dwSize = sizeof(entry);
    if (Process32FirstW(snapshot, &entry)) {
      do {
        if (entry.th32ParentProcessID == target &&
            entry.th32ProcessID != target &&
            entry.th32ProcessID != GetCurrentProcessId()) {
          HANDLE child =
              OpenProcess(PROCESS_TERMINATE, FALSE, entry.th32ProcessID);
          if (child != nullptr) {
            TerminateProcess(child, 0);
            CloseHandle(child);
          }
        }
      } while (Process32NextW(snapshot, &entry));
    }
    CloseHandle(snapshot);
  }
  HANDLE process = OpenProcess(PROCESS_TERMINATE, FALSE, target);
  if (process == nullptr) return false;
  bool ok = TerminateProcess(process, 0) != 0;
  CloseHandle(process);
  return ok;
}

int SystemOps::KillByName(const std::string& exe_name) {
  int killed = 0;
  for (DWORD pid : FindProcessIds(exe_name)) {
    if (KillPid(static_cast<int>(pid))) killed++;
  }
  return killed;
}

std::vector<int> SystemOps::PidsHoldingPort(int port) {
  std::vector<int> pids;
  if (port <= 0 || port > 65535) return pids;
  PMIB_TCPTABLE_OWNER_PID table = nullptr;
  DWORD size = 0;
  DWORD result = ERROR_INSUFFICIENT_BUFFER;
  for (int attempt = 0; attempt < 3 && result == ERROR_INSUFFICIENT_BUFFER;
       ++attempt) {
    GetExtendedTcpTable(nullptr, &size, FALSE, AF_INET,
                        TCP_TABLE_OWNER_PID_LISTENER, 0);
    if (size == 0) {
      free(table);
      return pids;
    }
    free(table);
    table = static_cast<PMIB_TCPTABLE_OWNER_PID>(malloc(size));
    if (table == nullptr) return pids;
    result = GetExtendedTcpTable(table, &size, FALSE, AF_INET,
                                 TCP_TABLE_OWNER_PID_LISTENER, 0);
  }
  if (result == ERROR_SUCCESS) {
    for (DWORD i = 0; i < table->dwNumEntries; ++i) {
      const MIB_TCPROW_OWNER_PID& row = table->table[i];
      const int local = ntohs(static_cast<u_short>(row.dwLocalPort));
      if (local != port) continue;
      const int pid = static_cast<int>(row.dwOwningPid);
      if (pid > 0 &&
          std::find(pids.begin(), pids.end(), pid) == pids.end()) {
        pids.push_back(pid);
      }
    }
  }
  free(table);
  return pids;
}

std::string SystemOps::ProcessNameOf(int pid) {
  if (pid <= 0) return std::string();
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE,
                               static_cast<DWORD>(pid));
  if (process == nullptr) return std::string();
  wchar_t buffer[MAX_PATH] = {0};
  DWORD size = MAX_PATH;
  std::string name;
  if (QueryFullProcessImageNameW(process, 0, buffer, &size)) {
    const std::wstring full(buffer, size);
    const size_t slash = full.find_last_of(L"\\/");
    const std::wstring base =
        slash == std::wstring::npos ? full : full.substr(slash + 1);
    name = ToUtf8(base);
  }
  CloseHandle(process);
  return name;
}

std::string SystemOps::ForegroundProcessName() {
  const HWND foreground = GetForegroundWindow();
  if (foreground == nullptr) return std::string();
  DWORD pid = 0;
  GetWindowThreadProcessId(foreground, &pid);
  return pid > 0 ? ProcessNameOf(static_cast<int>(pid)) : std::string();
}

std::string SystemOps::ProcessPathOf(int pid) {
  if (pid <= 0) return std::string();
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE,
                               static_cast<DWORD>(pid));
  if (process == nullptr) return std::string();
  wchar_t buffer[MAX_PATH * 2] = {0};
  DWORD size = MAX_PATH * 2;
  std::string path;
  if (QueryFullProcessImageNameW(process, 0, buffer, &size)) {
    path = ToUtf8(std::wstring(buffer, size));
  }
  CloseHandle(process);
  return path;
}

bool SystemOps::IsRunning(const std::string& exe_name) {
  return !FindProcessIds(exe_name).empty();
}

std::vector<std::string> SystemOps::ListRunningCores() {
  std::vector<std::string> found;
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return found;

  std::unordered_set<std::string> targets;
  targets.reserve(sizeof(kForeignCores) / sizeof(kForeignCores[0]));
  for (const char* core : kForeignCores) {
    targets.insert(core);
  }

  const DWORD self_pid = GetCurrentProcessId();
  const auto umbrella_dirs = CollectUmbrellaExcludeDirsLower({});
  wchar_t win_buf[MAX_PATH] = {0};
  const UINT win_len = GetWindowsDirectoryW(win_buf, MAX_PATH);
  const std::string win_dir_lower =
      win_len > 0 ? NormalizeDirLower(ToUtf8(std::wstring(win_buf, win_len)))
                  : std::string();

  std::unordered_set<std::string> seen;
  PROCESSENTRY32W entry = {0};
  entry.dwSize = sizeof(entry);
  if (Process32FirstW(snapshot, &entry)) {
    do {
      if (entry.th32ProcessID <= 4 || entry.th32ProcessID == self_pid) continue;
      const std::string lower = ToLowerAscii(ToUtf8(entry.szExeFile));
      const std::string full_lower = NormalizeDirLower(
          ProcessPathOf(static_cast<int>(entry.th32ProcessID)));
      if (IsForeignVpnExeMatch(lower, full_lower, win_dir_lower, umbrella_dirs,
                               targets) &&
          seen.insert(lower).second) {
        found.push_back(lower);
      }
    } while (Process32NextW(snapshot, &entry));
  }
  CloseHandle(snapshot);
  return found;
}

int SystemOps::TerminateForeignVpns(
    const std::vector<std::string>& extra_exclude_dirs,
    const std::vector<int>& exclude_pids) {
  int closed = 0;

  static const wchar_t* kForeignServices[] = {
      L"CloudflareWARP",
      L"OpenVPNService",
      L"OpenVPNServiceInteractive",
      L"OpenVPNServiceLegacy",
      L"ProtonVPN Service",
      L"ProtonVPNCallout",
      L"nordvpn-service",
      L"NordVPN Service",
      L"ExpressVPN Service",
      L"Surfshark Service",
      L"WindscribeService",
      L"MullvadVPN",
      L"AmneziaVPN",
      L"AdGuardVPNService",
      L"Tailscale",
      L"ZeroTierOneService",
      L"HiddifyCliService",
  };
  SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (scm != nullptr) {
    for (const wchar_t* svc_name : kForeignServices) {
      SC_HANDLE svc = OpenServiceW(scm, svc_name, SERVICE_STOP | SERVICE_QUERY_STATUS);
      if (svc == nullptr) continue;
      SERVICE_STATUS_PROCESS ssp = {};
      DWORD needed = 0;
      if (QueryServiceStatusEx(svc, SC_STATUS_PROCESS_INFO,
                               reinterpret_cast<LPBYTE>(&ssp), sizeof(ssp),
                               &needed) &&
          ssp.dwCurrentState != SERVICE_STOPPED &&
          ssp.dwCurrentState != SERVICE_STOP_PENDING) {
        SERVICE_STATUS st = {};
        if (ControlService(svc, SERVICE_CONTROL_STOP, &st)) {
          ++closed;
        }
      }
      CloseServiceHandle(svc);
    }
    CloseServiceHandle(scm);
  }

  HMODULE ras_mod = LoadLibraryW(L"rasapi32.dll");
  if (ras_mod != nullptr) {
    using RasEnumFn = DWORD(WINAPI*)(LPRASCONNW, LPDWORD, LPDWORD);
    using RasHangUpFn = DWORD(WINAPI*)(HRASCONN);
    auto enum_fn = reinterpret_cast<RasEnumFn>(
        GetProcAddress(ras_mod, "RasEnumConnectionsW"));
    auto hangup_fn = reinterpret_cast<RasHangUpFn>(
        GetProcAddress(ras_mod, "RasHangUpW"));
    if (enum_fn != nullptr && hangup_fn != nullptr) {
      DWORD bytes = sizeof(RASCONNW) * 16;
      DWORD count = 0;
      std::vector<BYTE> ras_buf(bytes, 0);
      auto* conns = reinterpret_cast<LPRASCONNW>(ras_buf.data());
      conns[0].dwSize = sizeof(RASCONNW);
      DWORD rc = enum_fn(conns, &bytes, &count);
      if (rc == ERROR_BUFFER_TOO_SMALL && bytes > 0) {
        ras_buf.assign(bytes, 0);
        conns = reinterpret_cast<LPRASCONNW>(ras_buf.data());
        conns[0].dwSize = sizeof(RASCONNW);
        rc = enum_fn(conns, &bytes, &count);
      }
      if (rc == ERROR_SUCCESS && count > 0) {
        for (DWORD i = 0; i < count; ++i) {
          if (conns[i].hrasconn != nullptr &&
              hangup_fn(conns[i].hrasconn) == ERROR_SUCCESS) {
            ++closed;
          }
        }
      }
    }
    FreeLibrary(ras_mod);
  }

  std::unordered_set<std::string> targets;
  targets.reserve(sizeof(kForeignCores) / sizeof(kForeignCores[0]));
  for (const char* core : kForeignCores) {
    targets.insert(core);
  }
  const DWORD self_pid = GetCurrentProcessId();
  std::unordered_set<DWORD> protected_pids;
  protected_pids.insert(self_pid);
  for (int pid : exclude_pids) {
    if (pid > 0) protected_pids.insert(static_cast<DWORD>(pid));
  }
  const auto umbrella_dirs = CollectUmbrellaExcludeDirsLower(extra_exclude_dirs);
  wchar_t win_buf[MAX_PATH] = {0};
  const UINT win_len = GetWindowsDirectoryW(win_buf, MAX_PATH);
  const std::string win_dir_lower =
      win_len > 0 ? NormalizeDirLower(ToUtf8(std::wstring(win_buf, win_len)))
                  : std::string();

  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot != INVALID_HANDLE_VALUE) {
    std::unordered_map<DWORD, std::vector<DWORD>> children;
    std::vector<DWORD> matched_roots;
    PROCESSENTRY32W entry = {0};
    entry.dwSize = sizeof(entry);
    if (Process32FirstW(snapshot, &entry)) {
      do {
        const DWORD pid = entry.th32ProcessID;
        if (pid <= 4) continue;
        children[entry.th32ParentProcessID].push_back(pid);
        if (protected_pids.count(pid) > 0) continue;
        const std::string lower = ToLowerAscii(ToUtf8(entry.szExeFile));
        const std::string full_lower =
            NormalizeDirLower(ProcessPathOf(static_cast<int>(pid)));
        if (IsForeignVpnExeMatch(lower, full_lower, win_dir_lower,
                                 umbrella_dirs, targets)) {
          matched_roots.push_back(pid);
        }
      } while (Process32NextW(snapshot, &entry));
    }
    CloseHandle(snapshot);

    std::unordered_set<DWORD> kill_set;
    std::vector<DWORD> queue;
    for (DWORD root_pid : matched_roots) {
      if (kill_set.insert(root_pid).second) {
        queue.push_back(root_pid);
      }
    }
    for (size_t i = 0; i < queue.size(); ++i) {
      auto it = children.find(queue[i]);
      if (it == children.end()) continue;
      for (DWORD child_pid : it->second) {
        if (child_pid > 4 && protected_pids.count(child_pid) == 0 &&
            kill_set.insert(child_pid).second) {
          queue.push_back(child_pid);
        }
      }
    }
    for (DWORD pid : queue) {
      HANDLE proc = OpenProcess(PROCESS_TERMINATE, FALSE, pid);
      if (proc != nullptr) {
        if (TerminateProcess(proc, 0) != FALSE) {
          ++closed;
        }
        CloseHandle(proc);
      }
    }
  }

  if (SystemProxyEnabled() && DisableSystemProxy()) {
    ++closed;
  }
  return closed;
}

bool SystemOps::SystemProxyEnabled() {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER,
                    L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet "
                    L"Settings",
                    0, KEY_READ, &key) != ERROR_SUCCESS) {
    return false;
  }
  DWORD enabled = 0;
  DWORD size = sizeof(enabled);
  DWORD type = 0;
  LSTATUS status = RegQueryValueExW(key, L"ProxyEnable", nullptr, &type,
                                    reinterpret_cast<LPBYTE>(&enabled), &size);
  RegCloseKey(key);
  return status == ERROR_SUCCESS && type == REG_DWORD && enabled != 0;
}

bool SystemOps::DisableSystemProxy() {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER,
                    L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet "
                    L"Settings",
                    0, KEY_READ | KEY_WRITE, &key) != ERROR_SUCCESS) {
    return false;
  }
  DWORD enabled = 0;
  DWORD enabled_size = sizeof(enabled);
  DWORD enabled_type = 0;
  const bool was_enabled =
      RegQueryValueExW(key, L"ProxyEnable", nullptr, &enabled_type,
                       reinterpret_cast<LPBYTE>(&enabled),
                       &enabled_size) == ERROR_SUCCESS &&
      enabled_type == REG_DWORD && enabled != 0;
  if (!was_enabled) {
    RegCloseKey(key);
    return true;
  }
  wchar_t server[512] = {0};
  DWORD server_size = sizeof(server) - sizeof(wchar_t);
  DWORD server_type = 0;
  const bool loopback =
      RegQueryValueExW(key, L"ProxyServer", nullptr, &server_type,
                       reinterpret_cast<LPBYTE>(server),
                       &server_size) == ERROR_SUCCESS &&
      (server_type == REG_SZ || server_type == REG_EXPAND_SZ) &&
      (ContainsWideInsensitive(server, L"127.0.0.1:") ||
       ContainsWideInsensitive(server, L"localhost:") ||
       ContainsWideInsensitive(server, L"[::1]:"));
  if (!loopback) {
    RegCloseKey(key);
    return true;
  }
  DWORD zero = 0;
  const LSTATUS disable_status = RegSetValueExW(
      key, L"ProxyEnable", 0, REG_DWORD,
      reinterpret_cast<const BYTE*>(&zero), sizeof(zero));
  if (disable_status == ERROR_SUCCESS) {
    RegDeleteValueW(key, L"ProxyOverride");
  }
  RegCloseKey(key);
  if (disable_status != ERROR_SUCCESS) {
    return false;
  }
  NotifyProxySettingsChangedFast();
  return true;
}

bool SystemOps::FlushDns() {
  wchar_t sys_dir[MAX_PATH] = {0};
  const UINT sys_len = GetSystemDirectoryW(sys_dir, MAX_PATH);
  if (sys_len == 0 || sys_len >= MAX_PATH) return false;
  return RunAndWait(L"\"" + std::wstring(sys_dir, sys_len) +
                    L"\\ipconfig.exe\" /flushdns");
}

TunnelStats SystemOps::ReadTunnelStats(const std::string& adapter_hint) {
  TunnelStats stats;
  ULONG flags = GAA_FLAG_INCLUDE_ALL_INTERFACES | GAA_FLAG_SKIP_ANYCAST |
                GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
  ULONG size = 16384;
  std::vector<BYTE> buffer;
  auto* addresses = static_cast<IP_ADAPTER_ADDRESSES*>(nullptr);
  for (int attempt = 0; attempt < 3; attempt++) {
    buffer.assign(size, 0);
    addresses = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
    ULONG result = GetAdaptersAddresses(AF_UNSPEC, flags, nullptr, addresses,
                                        &size);
    if (result == NO_ERROR) break;
    if (result != ERROR_BUFFER_OVERFLOW) return stats;
    addresses = nullptr;
  }
  if (addresses == nullptr) return stats;

  IP_ADAPTER_ADDRESSES* fallback = nullptr;
  for (auto* adapter = addresses; adapter != nullptr; adapter = adapter->Next) {
    for (auto* uni = adapter->FirstUnicastAddress; uni != nullptr;
         uni = uni->Next) {
      if (uni->Address.lpSockaddr == nullptr) continue;
      if (uni->Address.lpSockaddr->sa_family == AF_INET) {
        auto* sa = reinterpret_cast<sockaddr_in*>(uni->Address.lpSockaddr);
        if ((ntohl(sa->sin_addr.s_addr) & 0xFFFFFFF0u) == 0xAC130000u) {
          fallback = adapter;  // 172.19.0.0/28
          break;
        }
      } else if (uni->Address.lpSockaddr->sa_family == AF_INET6) {
        auto* sa6 = reinterpret_cast<sockaddr_in6*>(uni->Address.lpSockaddr);
        const BYTE* b = sa6->sin6_addr.s6_addr;
        if (b[0] == 0xfd && b[1] == 0xfe && b[2] == 0xdc && b[3] == 0xba &&
            b[4] == 0x98 && b[5] == 0x76 && (b[15] & 0xFC) == 0x00) {
          fallback = adapter;
          break;
        }
      }
    }
    if (fallback == adapter) break;
  }

  IP_ADAPTER_ADDRESSES* chosen = fallback;
  if (chosen == nullptr && !adapter_hint.empty()) {
    for (auto* adapter = addresses; adapter != nullptr; adapter = adapter->Next) {
      if (ContainsInsensitive(ToUtf8(adapter->FriendlyName), adapter_hint) ||
          ContainsInsensitive(ToUtf8(adapter->Description), adapter_hint)) {
        chosen = adapter;
        break;
      }
    }
  }
  if (chosen == nullptr) return stats;

#if defined(_WIN32_WINNT) && (_WIN32_WINNT >= 0x0600) && defined(IF_MAX_STRING_SIZE)
  MIB_IF_ROW2 row2 = {};
  row2.InterfaceLuid = chosen->Luid;
  row2.InterfaceIndex = chosen->IfIndex;
  if (GetIfEntry2(&row2) == NO_ERROR) {
    stats.rx_bytes = row2.InOctets;
    stats.tx_bytes = row2.OutOctets;
    stats.available = true;
    stats.adapter = ToUtf8(chosen->FriendlyName);
    return stats;
  }
#endif
  MIB_IFROW row = {};
  row.dwIndex = chosen->IfIndex;
  if (GetIfEntry(&row) != NO_ERROR) return stats;
  stats.rx_bytes = row.dwInOctets;
  stats.tx_bytes = row.dwOutOctets;
  stats.available = true;
  stats.adapter = ToUtf8(chosen->FriendlyName);
  return stats;
}

bool SystemOps::SetAutostart(bool enabled, const std::string& app_name) {
  std::wstring name = ToWide(app_name);
  if (!enabled) {
    return DeleteRegistryValue(HKEY_CURRENT_USER, kRunKey, name);
  }
  std::string exe = ExecutablePath();
  if (exe.empty()) return false;
  std::wstring value = ToWide(Quote(exe) + " --autostart --minimized");
  return WriteRegistryString(HKEY_CURRENT_USER, kRunKey, name, value);
}

bool SystemOps::AutostartEnabled(const std::string& app_name) {
  std::wstring value;
  return ReadRegistryString(HKEY_CURRENT_USER, kRunKey, ToWide(app_name),
                            &value) &&
         !value.empty();
}

std::map<std::string, std::string> SystemOps::ResolveProcessLabels(
    const std::vector<std::string>& names) {
  std::map<std::string, std::string> result;
  if (names.empty()) return result;

  auto read_pe_label = [](const std::wstring& exe_path) -> std::string {
    if (exe_path.empty()) return std::string();
    const DWORD attrs = GetFileAttributesW(exe_path.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_DIRECTORY)) {
      return std::string();
    }
    DWORD dummy = 0;
    const DWORD size = GetFileVersionInfoSizeW(exe_path.c_str(), &dummy);
    if (size == 0 || size > 4 * 1024 * 1024) return std::string();
    std::vector<BYTE> data(size);
    if (!GetFileVersionInfoW(exe_path.c_str(), 0, size, data.data())) {
      return std::string();
    }
    struct LangCp {
      WORD lang;
      WORD cp;
    };
    LangCp* trans = nullptr;
    UINT trans_len = 0;
    std::vector<LangCp> probes;
    if (VerQueryValueW(data.data(), L"\\VarFileInfo\\Translation",
                       reinterpret_cast<LPVOID*>(&trans), &trans_len) &&
        trans != nullptr && trans_len >= sizeof(LangCp)) {
      probes.push_back(trans[0]);
    }
    probes.push_back(LangCp{0x0409, 0x04B0});
    probes.push_back(LangCp{0x0409, 0x04E4});

    auto query_field = [&](const wchar_t* field) -> std::string {
      for (const LangCp& lc : probes) {
        wchar_t q[128] = {0};
        swprintf_s(q, L"\\StringFileInfo\\%04x%04x\\%s", lc.lang, lc.cp, field);
        wchar_t* val = nullptr;
        UINT val_len = 0;
        if (VerQueryValueW(data.data(), q, reinterpret_cast<LPVOID*>(&val),
                           &val_len) &&
            val != nullptr && val_len > 0) {
          std::string utf8 = ToUtf8(std::wstring(val));
          while (!utf8.empty() &&
                 (utf8.back() == ' ' || utf8.back() == '\t' ||
                  utf8.back() == '\r' || utf8.back() == '\n')) {
            utf8.pop_back();
          }
          size_t lead = 0;
          while (lead < utf8.size() &&
                 (utf8[lead] == ' ' || utf8[lead] == '\t')) {
            ++lead;
          }
          utf8 = utf8.substr(lead);
          if (!utf8.empty()) return utf8;
        }
      }
      return std::string();
    };

    std::string desc = query_field(L"FileDescription");
    std::string prod = query_field(L"ProductName");
    const std::string desc_low = ToLowerAscii(desc);
    const bool generic_desc =
        desc_low.empty() || desc_low == "application" ||
        desc_low == "launcher" || desc_low == "setup" ||
        desc_low == "electron" || desc_low == "nwjs" ||
        desc_low == "flutter" || desc_low == "winstore.app" ||
        desc_low == "microsoft.windowsstore" ||
        desc_low.find(".exe") != std::string::npos;
    if (!generic_desc) {
      return desc;
    }
    const std::string prod_low = ToLowerAscii(prod);
    if (!prod.empty() &&
        prod_low != "electron" &&
        prod_low != "winstore.app" &&
        !(prod_low.find("windows") != std::string::npos &&
          prod_low.find("operating system") != std::string::npos) &&
        prod_low.find(".exe") == std::string::npos) {
      return prod;
    }
    return std::string();
  };

  std::unordered_map<std::string, std::wstring> running_paths;
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32W entry = {};
    entry.dwSize = sizeof(entry);
    if (Process32FirstW(snap, &entry)) {
      do {
        const std::string exe_key = ToLowerAscii(ToUtf8(entry.szExeFile));
        if (exe_key.empty() || running_paths.count(exe_key) > 0) continue;
        HANDLE proc =
            OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, entry.th32ProcessID);
        if (proc != nullptr) {
          wchar_t buf[MAX_PATH * 4] = {0};
          DWORD len = static_cast<DWORD>(sizeof(buf) / sizeof(buf[0]));
          if (QueryFullProcessImageNameW(proc, 0, buf, &len) && len > 0) {
            running_paths[exe_key] = std::wstring(buf, len);
          }
          CloseHandle(proc);
        }
      } while (Process32NextW(snap, &entry));
    }
    CloseHandle(snap);
  }

  auto is_ignored_windows_process = [](const std::string& exe_key,
                                       const std::wstring& exe_path,
                                       const std::string& label_utf8) -> bool {
    static const char* const kAllowedSystemUtils[] = {
        "explorer.exe", "notepad.exe", "cmd.exe", "powershell.exe", "pwsh.exe",
        "wt.exe", "windowsterminal.exe", "mstsc.exe", "winstore.app.exe",
        "calc.exe", "mspaint.exe", "snippingtool.exe",
    };
    for (const char* allowed : kAllowedSystemUtils) {
      if (exe_key == allowed) return false;
    }

    const std::string path_low = ToLowerAscii(ToUtf8(exe_path));
    if (!path_low.empty()) {
      const std::string normalized_path = [&]() {
        std::string s = path_low;
        for (char& ch : s) {
          if (ch == '/') ch = '\\';
        }
        return s;
      }();
      static const char* const kIgnoredPathSegments[] = {
          "\\windows\\system32\\",
          "\\windows\\syswow64\\",
          "\\windows\\systemapps\\",
          "\\windows\\servicing\\",
          "\\windows\\winsxs\\",
          "\\windows defender\\",
          "\\microsoft\\edgewebview\\",
          "\\webview2\\",
          "\\microsoft\\edgeupdate\\",
          "\\google\\update\\",
          "\\sing-box\\",
      };
      for (const char* seg : kIgnoredPathSegments) {
        if (normalized_path.find(seg) != std::string::npos) {
          return true;
        }
      }
    }

    const std::string lbl_low = ToLowerAscii(label_utf8);
    if (!lbl_low.empty()) {
      static const char* const kIgnoredLabels[] = {
          "webview2",
          "telemetry",
          "crashpad",
          "crash handler",
          "software reporter",
          "host process for windows",
          "windows service host",
          "background task host",
          "microsoft edge update",
          "google update",
          "umbrella vpn",
      };
      for (const char* pat : kIgnoredLabels) {
        if (lbl_low.find(pat) != std::string::npos) {
          return true;
        }
      }
    }
    return false;
  };

  for (const std::string& raw : names) {
    if (raw.empty()) continue;
    const std::string exe_key = ToLowerAscii(ExtractFileName(raw));
    std::wstring path;
    if (raw.find('\\') != std::string::npos || raw.find('/') != std::string::npos) {
      path = ToWide(raw);
    }
    if (path.empty()) {
      auto it = running_paths.find(exe_key);
      if (it != running_paths.end()) {
        path = it->second;
      }
    }
    std::string label = read_pe_label(path);
    if (is_ignored_windows_process(exe_key, path, label)) {
      result[raw] = "__UMBRELLA_IGNORE_PROCESS__";
      continue;
    }
    if (!label.empty()) {
      result[raw] = label;
    }
  }
  return result;
}

int64_t SystemOps::ProcessCpuTimeMicros() {
  FILETIME create_time = {};
  FILETIME exit_time = {};
  FILETIME kernel_time = {};
  FILETIME user_time = {};
  if (GetProcessTimes(GetCurrentProcess(), &create_time, &exit_time,
                      &kernel_time, &user_time) == 0) {
    return -1;
  }
  ULARGE_INTEGER k = {};
  k.LowPart = kernel_time.dwLowDateTime;
  k.HighPart = kernel_time.dwHighDateTime;
  ULARGE_INTEGER u = {};
  u.LowPart = user_time.dwLowDateTime;
  u.HighPart = user_time.dwHighDateTime;
  return static_cast<int64_t>((k.QuadPart + u.QuadPart) / 10ULL);
}

namespace {

bool DecodeHexSha1(const std::string& hex, std::vector<BYTE>* out_bytes) {
  std::string cleaned;
  cleaned.reserve(40);
  for (char c : hex) {
    if (std::isxdigit(static_cast<unsigned char>(c))) {
      cleaned.push_back(c);
    }
  }
  if (cleaned.size() != 40) return false;
  out_bytes->resize(20);
  for (size_t i = 0; i < 20; ++i) {
    auto nib = [](char ch) -> int {
      if (ch >= '0' && ch <= '9') return ch - '0';
      if (ch >= 'a' && ch <= 'f') return 10 + (ch - 'a');
      if (ch >= 'A' && ch <= 'F') return 10 + (ch - 'A');
      return 0;
    };
    (*out_bytes)[i] = static_cast<BYTE>((nib(cleaned[i * 2]) << 4) |
                                        nib(cleaned[i * 2 + 1]));
  }
  return true;
}

bool FindCertInRootStore(DWORD store_location, const std::vector<BYTE>& sha1_bytes) {
  HCERTSTORE store = CertOpenStore(
      CERT_STORE_PROV_SYSTEM_W, 0, 0,
      store_location | CERT_STORE_OPEN_EXISTING_FLAG | CERT_STORE_READONLY_FLAG,
      L"Root");
  if (!store) return false;
  CRYPT_HASH_BLOB blob = {};
  blob.cbData = static_cast<DWORD>(sha1_bytes.size());
  blob.pbData = const_cast<BYTE*>(sha1_bytes.data());
  PCCERT_CONTEXT found = CertFindCertificateInStore(
      store, X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, 0, CERT_FIND_SHA1_HASH,
      &blob, nullptr);
  const bool exists = found != nullptr;
  if (found) CertFreeCertificateContext(found);
  CertCloseStore(store, 0);
  return exists;
}

bool DeleteCertFromRootStore(DWORD store_location,
                             const std::vector<BYTE>& sha1_bytes) {
  HCERTSTORE store = CertOpenStore(
      CERT_STORE_PROV_SYSTEM_W, 0, 0,
      store_location | CERT_STORE_OPEN_EXISTING_FLAG, L"Root");
  if (!store) return false;
  bool removed = false;
  CRYPT_HASH_BLOB blob = {};
  blob.cbData = static_cast<DWORD>(sha1_bytes.size());
  blob.pbData = const_cast<BYTE*>(sha1_bytes.data());
  while (true) {
    PCCERT_CONTEXT found = CertFindCertificateInStore(
        store, X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, 0, CERT_FIND_SHA1_HASH,
        &blob, nullptr);
    if (!found) break;
    if (CertDeleteCertificateFromStore(found)) {
      removed = true;
    } else {
      break;
    }
  }
  CertCloseStore(store, 0);
  return removed;
}

}  // namespace

bool SystemOps::IsHttpsCaTrusted(const std::string& sha1_hex) {
  std::vector<BYTE> sha1_bytes;
  if (!DecodeHexSha1(sha1_hex, &sha1_bytes)) return false;
  if (FindCertInRootStore(CERT_SYSTEM_STORE_CURRENT_USER, sha1_bytes)) {
    return true;
  }
  return FindCertInRootStore(CERT_SYSTEM_STORE_LOCAL_MACHINE, sha1_bytes);
}

bool SystemOps::InstallHttpsCa(const std::string& cert_pem) {
  if (cert_pem.empty()) return false;
  DWORD der_len = 0;
  if (!CryptStringToBinaryA(cert_pem.c_str(),
                            static_cast<DWORD>(cert_pem.size()),
                            CRYPT_STRING_BASE64HEADER, nullptr, &der_len,
                            nullptr, nullptr) ||
      der_len == 0) {
    return false;
  }
  std::vector<BYTE> der(der_len);
  if (!CryptStringToBinaryA(cert_pem.c_str(),
                            static_cast<DWORD>(cert_pem.size()),
                            CRYPT_STRING_BASE64HEADER, der.data(), &der_len,
                            nullptr, nullptr)) {
    return false;
  }
  PCCERT_CONTEXT cert = CertCreateCertificateContext(
      X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, der.data(), der_len);
  if (!cert) return false;

  BYTE hash[20] = {};
  DWORD hash_len = sizeof(hash);
  if (CertGetCertificateContextProperty(cert, CERT_SHA1_HASH_PROP_ID, hash,
                                        &hash_len) &&
      hash_len == 20) {
    std::vector<BYTE> sha1_vec(hash, hash + 20);
    if (FindCertInRootStore(CERT_SYSTEM_STORE_CURRENT_USER, sha1_vec) ||
        FindCertInRootStore(CERT_SYSTEM_STORE_LOCAL_MACHINE, sha1_vec)) {
      CertFreeCertificateContext(cert);
      return true;
    }
  }

  HCERTSTORE store = CertOpenStore(
      CERT_STORE_PROV_SYSTEM_W, 0, 0, CERT_SYSTEM_STORE_CURRENT_USER, L"Root");
  if (!store) {
    CertFreeCertificateContext(cert);
    return false;
  }
  const BOOL added = CertAddCertificateContextToStore(
      store, cert, CERT_STORE_ADD_REPLACE_EXISTING, nullptr);
  CertCloseStore(store, 0);
  CertFreeCertificateContext(cert);
  return added == TRUE;
}

bool SystemOps::RemoveHttpsCa(const std::string& sha1_hex) {
  std::vector<BYTE> sha1_bytes;
  if (!DecodeHexSha1(sha1_hex, &sha1_bytes)) return false;
  bool any = DeleteCertFromRootStore(CERT_SYSTEM_STORE_CURRENT_USER, sha1_bytes);
  if (IsElevated()) {
    if (DeleteCertFromRootStore(CERT_SYSTEM_STORE_LOCAL_MACHINE, sha1_bytes)) {
      any = true;
    }
  }
  return any;
}

namespace {

std::string Base64EncodeBytes(const BYTE* data, size_t size) {
  DWORD encoded_size = 0;
  if (!CryptBinaryToStringA(data, static_cast<DWORD>(size),
                            CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF,
                            nullptr, &encoded_size)) {
    return std::string();
  }
  std::string out(encoded_size, '\0');
  if (!CryptBinaryToStringA(data, static_cast<DWORD>(size),
                            CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF,
                            out.data(), &encoded_size)) {
    return std::string();
  }
  while (!out.empty() && out.back() == '\0') out.pop_back();
  return out;
}

bool Base64DecodeBytes(const std::string& text, std::vector<BYTE>* out) {
  DWORD decoded_size = 0;
  if (!CryptStringToBinaryA(text.c_str(), static_cast<DWORD>(text.size()),
                            CRYPT_STRING_BASE64, nullptr, &decoded_size,
                            nullptr, nullptr)) {
    return false;
  }
  out->assign(decoded_size, 0);
  return CryptStringToBinaryA(text.c_str(),
                               static_cast<DWORD>(text.size()),
                               CRYPT_STRING_BASE64, out->data(),
                               &decoded_size, nullptr, nullptr) != FALSE;
}

constexpr wchar_t kKillSwitchGroup[] = L"UmbrellaVPN KillSwitch";
constexpr wchar_t kKillSwitchRulePrefix[] = L"UmbrellaVPN-KillSwitch-";

struct ComInit {
  bool initialized = false;
  ComInit() {
    const HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    initialized = SUCCEEDED(hr);
  }
  ~ComInit() {
    if (initialized) CoUninitialize();
  }
};

INetFwPolicy2* FirewallPolicy() {
  INetFwPolicy2* policy = nullptr;
  const HRESULT hr = CoCreateInstance(
      __uuidof(NetFwPolicy2), nullptr, CLSCTX_INPROC_SERVER,
      __uuidof(INetFwPolicy2), reinterpret_cast<void**>(&policy));
  return SUCCEEDED(hr) ? policy : nullptr;
}

bool AddAllowRule(INetFwRules* rules, const std::wstring& name,
                  const std::wstring& program,
                  const std::wstring& remote_addresses,
                  const std::wstring& remote_ports, long protocol) {
  INetFwRule* rule = nullptr;
  HRESULT hr = CoCreateInstance(__uuidof(NetFwRule), nullptr,
                                CLSCTX_INPROC_SERVER, __uuidof(INetFwRule),
                                reinterpret_cast<void**>(&rule));
  if (FAILED(hr) || rule == nullptr) return false;
  auto set_bstr = [](HRESULT (STDMETHODCALLTYPE INetFwRule::*setter)(BSTR),
                     INetFwRule* target, const std::wstring& value) {
    BSTR bstr = SysAllocString(value.c_str());
    const HRESULT result = (target->*setter)(bstr);
    SysFreeString(bstr);
    return SUCCEEDED(result);
  };
  bool ok = set_bstr(&INetFwRule::put_Name, rule, name);
  ok = set_bstr(&INetFwRule::put_Grouping, rule, kKillSwitchGroup) && ok;
  if (!program.empty()) {
    ok = set_bstr(&INetFwRule::put_ApplicationName, rule, program) && ok;
  }
  if (!remote_addresses.empty()) {
    ok = set_bstr(&INetFwRule::put_RemoteAddresses, rule,
                  remote_addresses) && ok;
  }
  if (!remote_ports.empty()) {
    ok = set_bstr(&INetFwRule::put_RemotePorts, rule, remote_ports) && ok;
  }
  ok = SUCCEEDED(rule->put_Protocol(protocol)) && ok;
  ok = SUCCEEDED(rule->put_Direction(NET_FW_RULE_DIR_OUT)) && ok;
  ok = SUCCEEDED(rule->put_Action(NET_FW_ACTION_ALLOW)) && ok;
  ok = SUCCEEDED(rule->put_Profiles(NET_FW_PROFILE2_ALL)) && ok;
  ok = SUCCEEDED(rule->put_Enabled(VARIANT_TRUE)) && ok;
  if (ok) {
    BSTR name_bstr = SysAllocString(name.c_str());
    rules->Remove(name_bstr);  // replace any stale rule of ours
    SysFreeString(name_bstr);
    ok = SUCCEEDED(rules->Add(rule));
  }
  rule->Release();
  return ok;
}

void RemoveKillSwitchRules(INetFwRules* rules) {
  IUnknown* unknown = nullptr;
  if (FAILED(rules->get__NewEnum(&unknown)) || unknown == nullptr) return;
  IEnumVARIANT* enumerator = nullptr;
  if (FAILED(unknown->QueryInterface(__uuidof(IEnumVARIANT),
                                     reinterpret_cast<void**>(&enumerator))) ||
      enumerator == nullptr) {
    unknown->Release();
    return;
  }
  unknown->Release();
  std::vector<std::wstring> doomed;
  VARIANT item;
  VariantInit(&item);
  while (enumerator->Next(1, &item, nullptr) == S_OK) {
    if (item.vt == VT_DISPATCH && item.pdispVal != nullptr) {
      INetFwRule* rule = nullptr;
      if (SUCCEEDED(item.pdispVal->QueryInterface(
              __uuidof(INetFwRule), reinterpret_cast<void**>(&rule))) &&
          rule != nullptr) {
        BSTR name = nullptr;
        if (SUCCEEDED(rule->get_Name(&name)) && name != nullptr) {
          const std::wstring wide(name);
          if (wide.rfind(kKillSwitchRulePrefix, 0) == 0) {
            doomed.push_back(wide);
          }
          SysFreeString(name);
        }
        rule->Release();
      }
    }
    VariantClear(&item);
  }
  enumerator->Release();
  for (const std::wstring& name : doomed) {
    BSTR bstr = SysAllocString(name.c_str());
    rules->Remove(bstr);
    SysFreeString(bstr);
  }
}

bool SetDefaultOutbound(INetFwPolicy2* policy, NET_FW_ACTION action) {
  const NET_FW_PROFILE_TYPE2 profiles[] = {NET_FW_PROFILE2_DOMAIN,
                                           NET_FW_PROFILE2_PRIVATE,
                                           NET_FW_PROFILE2_PUBLIC};
  bool ok = true;
  for (const NET_FW_PROFILE_TYPE2 profile : profiles) {
    ok = SUCCEEDED(policy->put_DefaultOutboundAction(profile, action)) && ok;
  }
  return ok;
}

}  // namespace

std::string SystemOps::DpapiProtectBase64(
    const std::string& plaintext_utf8) {
  DATA_BLOB input;
  input.cbData = static_cast<DWORD>(plaintext_utf8.size());
  input.pbData = reinterpret_cast<BYTE*>(
      const_cast<char*>(plaintext_utf8.data()));
  DATA_BLOB output = {};
  if (!CryptProtectData(&input, L"UmbrellaVPN", nullptr, nullptr, nullptr,
                        CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return std::string();
  }
  std::string encoded = Base64EncodeBytes(output.pbData, output.cbData);
  LocalFree(output.pbData);
  return encoded;
}

std::string SystemOps::DpapiUnprotectBase64(
    const std::string& protected_base64) {
  std::vector<BYTE> cipher;
  if (!Base64DecodeBytes(protected_base64, &cipher) || cipher.empty()) {
    return std::string();
  }
  DATA_BLOB input;
  input.cbData = static_cast<DWORD>(cipher.size());
  input.pbData = cipher.data();
  DATA_BLOB output = {};
  if (!CryptUnprotectData(&input, nullptr, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return std::string();
  }
  std::string plain(reinterpret_cast<char*>(output.pbData), output.cbData);
  LocalFree(output.pbData);
  return plain;
}

bool SystemOps::KillSwitchEnable(
    const std::vector<std::string>& allowed_programs) {
  if (!IsElevated() || allowed_programs.empty()) return false;
  ComInit com;
  INetFwPolicy2* policy = FirewallPolicy();
  if (policy == nullptr) return false;
  INetFwRules* rules = nullptr;
  bool ok = SUCCEEDED(policy->get_Rules(&rules)) && rules != nullptr;
  if (ok) {
    int index = 0;
    for (const std::string& program : allowed_programs) {
      if (program.empty()) continue;
      const std::wstring name = std::wstring(kKillSwitchRulePrefix) +
                                L"app-" + std::to_wstring(index++);
      std::wstring wide_program;
      const int size = MultiByteToWideChar(
          CP_UTF8, 0, program.c_str(), static_cast<int>(program.size()),
          nullptr, 0);
      if (size > 0) {
        wide_program.assign(static_cast<size_t>(size), L'\0');
        MultiByteToWideChar(CP_UTF8, 0, program.c_str(),
                            static_cast<int>(program.size()),
                            wide_program.data(), size);
      }
      ok = AddAllowRule(rules, name, wide_program, L"", L"",
                        NET_FW_IP_PROTOCOL_ANY) && ok;
    }
    ok = AddAllowRule(rules,
                      std::wstring(kKillSwitchRulePrefix) + L"lan", L"",
                      L"127.0.0.0/8,::1/128,10.0.0.0/8,172.16.0.0/12,"
                      L"192.168.0.0/16,169.254.0.0/16,fe80::/10",
                      L"", NET_FW_IP_PROTOCOL_ANY) && ok;
    ok = AddAllowRule(rules,
                      std::wstring(kKillSwitchRulePrefix) + L"dhcp", L"",
                      L"", L"67", NET_FW_IP_PROTOCOL_UDP) && ok;
    ok = AddAllowRule(rules,
                      std::wstring(kKillSwitchRulePrefix) + L"dhcp6", L"",
                      L"", L"547", NET_FW_IP_PROTOCOL_UDP) && ok;
  }
  if (ok) {
    ok = SetDefaultOutbound(policy, NET_FW_ACTION_BLOCK);
  }
  if (!ok && rules != nullptr) {
    RemoveKillSwitchRules(rules);
    SetDefaultOutbound(policy, NET_FW_ACTION_ALLOW);
  }
  if (rules != nullptr) rules->Release();
  policy->Release();
  return ok;
}

bool SystemOps::KillSwitchDisable() {
  if (!IsElevated()) return false;
  ComInit com;
  INetFwPolicy2* policy = FirewallPolicy();
  if (policy == nullptr) return false;
  bool ok = SetDefaultOutbound(policy, NET_FW_ACTION_ALLOW);
  INetFwRules* rules = nullptr;
  if (SUCCEEDED(policy->get_Rules(&rules)) && rules != nullptr) {
    RemoveKillSwitchRules(rules);
    rules->Release();
  }
  policy->Release();
  return ok;
}

bool SystemOps::KillSwitchActive() {
  ComInit com;
  INetFwPolicy2* policy = FirewallPolicy();
  if (policy == nullptr) return false;
  NET_FW_ACTION action = NET_FW_ACTION_ALLOW;
  const bool ok = SUCCEEDED(policy->get_DefaultOutboundAction(
      NET_FW_PROFILE2_PUBLIC, &action));
  policy->Release();
  return ok && action == NET_FW_ACTION_BLOCK;
}

}  // namespace umbrella
