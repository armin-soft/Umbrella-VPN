#ifndef UMBRELLA_SYSTEM_OPS_H_
#define UMBRELLA_SYSTEM_OPS_H_

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <winsock2.h>
#include <windows.h>

#include <atomic>
#include <cstdint>
#include <map>
#include <mutex>
#include <string>
#include <vector>

namespace umbrella {

struct DeviceInfo {
  std::string hostname;
  std::string username;
  std::string os;
  std::string os_edition;
  std::string os_display_version;
  int os_build = 0;
  std::string arch;
  std::string machine_id;
  std::string cpu;
  int cpu_cores = 0;
  int64_t ram_total_mb = 0;
  int64_t ram_used_mb = 0;
  int ram_load_percent = 0;
  int64_t disk_total_mb = 0;
  int64_t disk_free_mb = 0;
  int screen_width = 0;
  int screen_height = 0;
  bool has_battery = false;
  int battery_percent = -1;
  bool power_plugged = true;
  int64_t uptime_seconds = 0;
  std::string adapter_name;
  std::string local_ip;
  std::string adapter_mac;
  bool elevated = false;
};

struct TunnelStats {
  uint64_t rx_bytes = 0;
  uint64_t tx_bytes = 0;
  bool available = false;
  std::string adapter;
};

class SystemOps {
 public:
  static SystemOps& Instance();

  bool IsElevated();
  bool RelaunchElevated(const std::string& extra_args);
  bool RunElevated(const std::string& exe, const std::string& args);

  DeviceInfo CollectDeviceInfo();
  std::string LocalIpv4();
  std::string DefaultAdapterName();
  std::string DefaultAdapterMac();
  std::map<std::string, std::string> ResolveProcessLabels(
      const std::vector<std::string>& names);

  int PingHost(const std::string& host, int timeout_ms);
  int TcpPing(const std::string& host, int port, int timeout_ms);
  bool Resolves(const std::string& host);

  int Spawn(const std::string& exe, const std::string& args,
            const std::string& work_dir, bool hidden,
            const std::string& log_path = std::string());

  std::string LastSpawnError() const;
  bool AttachCoreJob(int pid);
  int ShutdownOwnedCores(bool skip_if_clean = false);
  bool KillPid(int pid);
  int KillByName(const std::string& exe_name);

  std::vector<int> PidsHoldingPort(int port);

  std::string ProcessNameOf(int pid);
  std::string ForegroundProcessName();

  std::string ProcessPathOf(int pid);
  bool IsRunning(const std::string& exe_name);
  std::vector<std::string> ListRunningCores();
  int TerminateForeignVpns(
      const std::vector<std::string>& extra_exclude_dirs = {},
      const std::vector<int>& exclude_pids = {});

  bool DisableSystemProxy();
  bool SystemProxyEnabled();

  bool FlushDns();
  TunnelStats ReadTunnelStats(const std::string& adapter_hint);

  bool SetAutostart(bool enabled, const std::string& app_name);
  bool AutostartEnabled(const std::string& app_name);
  int64_t ProcessCpuTimeMicros();

  bool IsHttpsCaTrusted(const std::string& sha1_hex);
  bool InstallHttpsCa(const std::string& cert_pem);
  bool RemoveHttpsCa(const std::string& sha1_hex);

  std::string DpapiProtectBase64(const std::string& plaintext_utf8);
  std::string DpapiUnprotectBase64(const std::string& protected_base64);

  bool KillSwitchEnable(const std::vector<std::string>& allowed_programs);
  bool KillSwitchDisable();
  bool KillSwitchActive();

  std::string ExecutablePath();

 private:
  SystemOps() = default;
  bool RunAndWait(const std::wstring& command_line);
  std::vector<DWORD> FindProcessIds(const std::string& exe_name);
  HANDLE EnsureCoreJobLocked();
  int KillOwnedCoreTreeSinglePass();
  void NotifyProxySettingsChangedFast();
  void ClearLoopbackProxyFast();

  std::mutex mutex_;
  HANDLE core_job_ = nullptr;
  std::atomic<bool> shutdown_clean_{false};
  mutable DWORD last_spawn_error_ = 0;
};

}  // namespace umbrella

#endif  // UMBRELLA_SYSTEM_OPS_H_
