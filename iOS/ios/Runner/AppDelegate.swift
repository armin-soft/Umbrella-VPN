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
      switch call.method {
      case "ensureVpnPermission":
        result(true)
      case "openVpnSystemSettings", "openCertificateSettings":
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
        result(true)
      case "openExternalUrl":
        let args = call.arguments as? [String: Any]
        if let raw = args?["url"] as? String, let url = URL(string: raw) {
          UIApplication.shared.open(url)
          result(true)
        } else {
          result(false)
        }
      case "setNotificationsEnabled":
        let args = call.arguments as? [String: Any]
        if (args?["enabled"] as? Bool) == true {
          UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .badge, .sound]
          ) { _, _ in }
        }
        result(true)
      case "getBatteryOptimizationStatus":
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        result([
          "hasBattery": true,
          "onBattery": UIDevice.current.batteryState == .unplugged,
          "energySaver": ProcessInfo.processInfo.isLowPowerModeEnabled,
          "batteryPercent": level >= 0 ? Int(level * 100) : -1,
          "ignoringBatteryOptimizations": true,
        ])
      case "foregroundProcess":
        result([
          "packageName": Bundle.main.bundleIdentifier ?? "",
          "name": "فیلترشکن آمبرلا",
          "isSystem": false,
        ])
      case "startCore":
        let args = call.arguments as? [String: Any]
        UmbrellaTunnel.start(
          configPath: args?["configPath"] as? String ?? "",
          settingsJson: args?["settingsJson"] as? String ?? "",
          result: result
        )
      case "getCoreStatus":
        UmbrellaTunnel.status(result: result)
      case "stopCore":
        NETunnelProviderManager.loadAllFromPreferences { managers, _ in
          managers?.forEach { $0.connection.stopVPNTunnel() }
          result(true)
        }
      default:
        result(false)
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
