import Darwin
import Flutter
import NetworkExtension
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "UmbrellaNative") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "ir.umbrella.app/native",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      func unsupported() {
        result(FlutterError(
          code: "unsupported",
          message: "\(call.method) is not available on iOS",
          details: nil
        ))
      }
      func notify(id: String) {
        let content = UNMutableNotificationContent()
        content.title = args["title"] as? String ?? "فیلترشکن آمبرلا"
        content.body = args["body"] as? String ?? ""
        content.sound = .default
        let request = UNNotificationRequest(
          identifier: id, content: content, trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
          DispatchQueue.main.async { result(error == nil) }
        }
      }
      switch call.method {
      case "ensureVpnPermission":
        NETunnelProviderManager.loadAllFromPreferences { managers, error in
          if error != nil {
            result(false)
            return
          }
          result(managers?.contains { $0.isEnabled } ?? false)
        }
      case "openVpnSystemSettings", "openCertificateSettings":
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url) { opened in result(opened) }
        } else {
          result(false)
        }
      case "openExternalUrl":
        if let raw = args["url"] as? String, let url = URL(string: raw) {
          UIApplication.shared.open(url) { opened in result(opened) }
        } else {
          result(false)
        }
      case "setNotificationsEnabled":
        if (args["enabled"] as? Bool) == true {
          UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .badge, .sound]
          ) { granted, _ in
            DispatchQueue.main.async { result(granted) }
          }
        } else {
          unsupported()
        }
      case "showOccasionNotice":
        notify(id: "umbrella.occasion")
      case "cancelOccasionNotice":
        UNUserNotificationCenter.current()
          .removePendingNotificationRequests(
            withIdentifiers: ["umbrella.occasion"])
        UNUserNotificationCenter.current()
          .removeDeliveredNotifications(
            withIdentifiers: ["umbrella.occasion"])
        result(true)
      case "showTrayBalloon", "showPromoBalloon":
        notify(id: "umbrella.notice")
      case "updateConnectedNotification":
        notify(id: "umbrella.connected")
      case "foregroundProcess":
        result("")
      case "getPlatformInfo":
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        let disk = try? FileManager.default.attributesOfFileSystem(
          forPath: NSHomeDirectory())
        let diskTotal = (disk?[.systemSize] as? NSNumber)?.int64Value ?? 0
        let diskFree = (disk?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        var info: [String: Any] = [
          "deviceName": UIDevice.current.name,
          "manufacturer": "Apple",
          "model": UIDevice.current.model,
          "osVersion": UIDevice.current.systemVersion,
          "sdkInt": 0,
          "abi": "arm64",
          "isTelevision": false,
          "hasLeanback": false,
          "uiModeType": 0,
          "ramTotalMb": Int(ProcessInfo.processInfo.physicalMemory / 1048576),
          "ramUsedMb": 0,
          "ramLoadPercent": 0,
          "diskTotalMb": Int(diskTotal / 1048576),
          "diskFreeMb": Int(diskFree / 1048576),
          "batteryPercent": level >= 0 ? Int(level * 100) : -1,
          "powerPlugged": UIDevice.current.batteryState != .unplugged,
          "isPowerSaveMode": ProcessInfo.processInfo.isLowPowerModeEnabled,
          "uptimeSeconds": Int(ProcessInfo.processInfo.systemUptime),
          "batteryOptimized": false,
          "canRequestInstallPackages": false,
          "notificationGranted": false,
        ]
        UNUserNotificationCenter.current().getNotificationSettings { settings in
          info["notificationGranted"] =
            settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
          DispatchQueue.main.async { result(info) }
        }
      case "getLanIps":
        result(UmbrellaNetwork.lanIps())
      case "networkState":
        let ips = UmbrellaNetwork.lanIps()
        result([
          "online": !ips.isEmpty,
          "fingerprint": ips.first ?? "",
        ])
      case "consumeRecentCrashes", "getInstalledApps",
           "consumePendingBackgroundSecurityEvents":
        result([String]())
      case "resolveAppLabels":
        result([String: String]())
      case "startCore":
        UmbrellaTunnel.start(
          configPath: args["configPath"] as? String ?? "",
          settingsJson: args["settingsJson"] as? String ?? "",
          result: result
        )
      case "getCoreStatus":
        UmbrellaTunnel.status(result: result)
      case "stopCore":
        NETunnelProviderManager.loadAllFromPreferences { managers, error in
          if error != nil {
            result(false)
            return
          }
          managers?.forEach { $0.connection.stopVPNTunnel() }
          result(true)
        }
      default:
        unsupported()
      }
    }
    let events = FlutterEventChannel(
      name: "ir.umbrella.app/service_events",
      binaryMessenger: registrar.messenger()
    )
    events.setStreamHandler(UmbrellaEventHandler())
  }
}

final class UmbrellaEventHandler: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?
  private var observer: NSObjectProtocol?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    observer = NotificationCenter.default.addObserver(
      forName: .NEVPNStatusDidChange,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      guard let connection = notification.object as? NEVPNConnection else { return }
      let status: String
      switch connection.status {
      case .connected: status = "connected"
      case .connecting, .reasserting: status = "connecting"
      case .disconnecting: status = "disconnecting"
      case .disconnected, .invalid: status = "disconnected"
      @unknown default: status = "unknown"
      }
      self?.sink?([
        "type": "vpnStatus",
        "status": status,
        "online": connection.status == .connected,
      ])
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    if let observer = observer {
      NotificationCenter.default.removeObserver(observer)
    }
    observer = nil
    sink = nil
    return nil
  }
}

enum UmbrellaTunnel {
  static let appGroup = "group.ir.umbrella.vpn"
  static let providerBundleId = "ir.umbrella.vpn.PacketTunnel"

  static func start(configPath: String, settingsJson: String,
                    result: @escaping FlutterResult) {
    guard let shared = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    ) else {
      result(["ok": false, "error": "app_group_missing",
              "message": "App Group در دسترس نیست"])
      return
    }
    do {
      let config = try String(contentsOfFile: configPath, encoding: .utf8)
      if config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        result(["ok": false, "error": "empty_config",
                "message": "پیکربندی خالی است"])
        return
      }
      try config.write(
        to: shared.appendingPathComponent("umbrella-config.txt"),
        atomically: true, encoding: .utf8
      )
      try settingsJson.write(
        to: shared.appendingPathComponent("umbrella-settings.json"),
        atomically: true, encoding: .utf8
      )
    } catch {
      result(["ok": false, "error": "config_write_failed",
              "message": error.localizedDescription])
      return
    }
    NETunnelProviderManager.loadAllFromPreferences { managers, loadError in
      if let loadError {
        result(["ok": false, "error": "vpn_permission_denied",
                "message": loadError.localizedDescription])
        return
      }
      let manager = managers?.first ?? NETunnelProviderManager()
      let proto = NETunnelProviderProtocol()
      proto.providerBundleIdentifier = providerBundleId
      proto.serverAddress = "Umbrella"
      proto.providerConfiguration = ["appGroup": appGroup]
      manager.protocolConfiguration = proto
      manager.localizedDescription = "فیلترشکن آمبرلا"
      manager.isEnabled = true
      manager.saveToPreferences { saveError in
        if let saveError {
          result(["ok": false, "error": "vpn_permission_denied",
                  "message": saveError.localizedDescription])
          return
        }
        manager.loadFromPreferences { reloadError in
          if let reloadError {
            result(["ok": false, "error": "vpn_permission_denied",
                    "message": reloadError.localizedDescription])
            return
          }
          do {
            try manager.connection.startVPNTunnel()
            result(["ok": true, "error": "", "message": ""])
          } catch {
            result(["ok": false, "error": "tunnel_start_failed",
                    "message": error.localizedDescription])
          }
        }
      }
    }
  }

  static func status(result: @escaping FlutterResult) {
    NETunnelProviderManager.loadAllFromPreferences { managers, _ in
      let status = managers?.first?.connection.status ?? .invalid
      let running = status == .connected || status == .connecting
        || status == .reasserting
      result([
        "ok": true,
        "running": running,
        "connected": status == .connected,
        "status": String(describing: status),
      ])
    }
  }
}

enum UmbrellaNetwork {
  static func lanIps() -> [String] {
    var addresses: [String] = []
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let first = interfaces else {
      return addresses
    }
    defer { freeifaddrs(interfaces) }
    var pointer: UnsafeMutablePointer<ifaddrs>? = first
    while let current = pointer {
      let flags = Int32(current.pointee.ifa_flags)
      if let addr = current.pointee.ifa_addr,
         addr.pointee.sa_family == UInt8(AF_INET),
         flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(
          addr, socklen_t(addr.pointee.sa_len),
          &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST
        ) == 0 {
          addresses.append(String(cString: host))
        }
      }
      pointer = current.pointee.ifa_next
    }
    return addresses
  }
}
