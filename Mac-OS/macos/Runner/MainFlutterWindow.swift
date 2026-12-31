import Cocoa
import FlutterMacOS
import IOKit
import IOKit.ps
import Security
import UserNotifications

class MainFlutterWindow: NSWindow {
  private var umbrellaNative: UmbrellaNative?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.contentMinSize = NSSize(width: 800, height: 480)

    RegisterGeneratedPlugins(registry: flutterViewController)
    umbrellaNative = UmbrellaNative(
      messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

final class UmbrellaNative: NSObject, FlutterStreamHandler {
  private var methodChannel: FlutterMethodChannel?
  private var trayChannel: FlutterEventChannel?
  private var traySink: FlutterEventSink?
  private var statusItem: NSStatusItem?
  private var connectLabel = "اتصال به فیلترشکن"
  private var disconnectLabel = "قطع اتصال"
  private var connected = false

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    let channel = FlutterMethodChannel(
      name: "ir.umbrella.app/native", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    methodChannel = channel
    let tray = FlutterEventChannel(
      name: "ir.umbrella.app/tray", binaryMessenger: messenger)
    tray.setStreamHandler(self)
    trayChannel = tray
  }

  func onListen(
    withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    traySink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    traySink = nil
    return nil
  }

  private func sendTrayEvent(_ event: String) {
    traySink?(event)
  }

  private func trayInit() -> Bool {
    if statusItem != nil {
      return true
    }
    let item = NSStatusBar.system.statusItem(
      withLength: NSStatusItem.squareLength)
    guard let button = item.button else {
      return false
    }
    button.image = NSImage(
      systemSymbolName: "shield.fill", accessibilityDescription: "UmbrellaVPN")
    button.toolTip = "UmbrellaVPN"
    item.menu = buildMenu()
    statusItem = item
    return true
  }

  private func buildMenu() -> NSMenu {
    let menu = NSMenu()
    func add(_ title: String, _ action: Selector) {
      let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
      entry.target = self
      menu.addItem(entry)
    }
    add("نمایش برنامه", #selector(trayShow))
    add(connected ? disconnectLabel : connectLabel, #selector(trayToggle))
    add("سرورها", #selector(trayServers))
    add("تنظیمات", #selector(traySettings))
    menu.addItem(NSMenuItem.separator())
    add("خروج", #selector(trayQuit))
    return menu
  }

  @objc private func trayShow() { sendTrayEvent("show") }
  @objc private func trayToggle() { sendTrayEvent("toggle") }
  @objc private func trayServers() { sendTrayEvent("servers") }
  @objc private func traySettings() { sendTrayEvent("settings") }
  @objc private func trayQuit() { sendTrayEvent("quit") }

  private func trayBalloon(title: String, body: String) -> Bool {
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert]) { _, _ in }
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    let request = UNNotificationRequest(
      identifier: "ir.umbrella.vpn.tray", content: content, trigger: nil)
    center.add(request, withCompletionHandler: nil)
    return true
  }

  private func argString(_ call: FlutterMethodCall, _ key: String) -> String {
    guard let args = call.arguments as? [String: Any],
      let value = args[key] as? String
    else {
      return ""
    }
    return value
  }

  private func argBool(_ call: FlutterMethodCall, _ key: String) -> Bool {
    guard let args = call.arguments as? [String: Any],
      let value = args[key] as? Bool
    else {
      return false
    }
    return value
  }

  private func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  private func appleScriptQuote(_ value: String) -> String {
    value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
  }

  private func preservedEnv() -> String {
    let keys = ["HOME", "LANG"]
    return keys.compactMap { key in
      guard let value = ProcessInfo.processInfo.environment[key],
        !value.isEmpty
      else {
        return nil
      }
      return "\(key)=\(shellQuote(value))"
    }.joined(separator: " ")
  }

  private func runElevated(command: String) -> Bool {
    let script =
      "do shell script \"\(appleScriptQuote(command))\" "
      + "with administrator privileges"
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", script]
    do {
      try process.run()
    } catch {
      return false
    }
    process.waitUntilExit()
    return process.terminationStatus == 0
  }

  private func primaryInterface() -> (adapter: String, ip: String) {
    var adapter = ""
    var ip = ""
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let first = list else {
      return (adapter, ip)
    }
    defer { freeifaddrs(list) }
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let item = cursor {
      defer { cursor = item.pointee.ifa_next }
      guard let addr = item.pointee.ifa_addr,
        addr.pointee.sa_family == UInt8(AF_INET),
        item.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
        item.pointee.ifa_flags & UInt32(IFF_UP) != 0
      else {
        continue
      }
      var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      var sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
        $0.pointee
      }
      if inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(buffer.count))
        != nil
      {
        adapter = String(cString: item.pointee.ifa_name)
        ip = String(cString: buffer)
        break
      }
    }
    return (adapter, ip)
  }

  private func sysctlString(_ key: String) -> String {
    var size = 0
    guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else {
      return ""
    }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else {
      return ""
    }
    return String(cString: buffer)
  }

  private func powerStatus() -> [String: Any] {
    var hasBattery = false
    var onBattery = false
    var percent = -1
    if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue()
        as? [CFTypeRef]
    {
      for source in sources {
        guard
          let description = IOPSGetPowerSourceDescription(snapshot, source)?
            .takeUnretainedValue() as? [String: Any]
        else {
          continue
        }
        if (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType {
          hasBattery = true
          if let current = description[kIOPSCurrentCapacityKey] as? Int,
            let max = description[kIOPSMaxCapacityKey] as? Int, max > 0
          {
            percent = current * 100 / max
          }
          onBattery =
            (description[kIOPSPowerSourceStateKey] as? String)
            == kIOPSBatteryPowerValue
        }
      }
    }
    return [
      "known": true,
      "hasBattery": hasBattery,
      "onBattery": onBattery,
      "energySaver": false,
      "isLaptop": hasBattery,
      "batteryPercent": percent,
    ]
  }

  private func deviceInfo() -> [String: Any] {
    let primary = primaryInterface()
    let power = powerStatus()
    let version = ProcessInfo.processInfo.operatingSystemVersion
    let cpu = sysctlString("machdep.cpu.brand_string")
    var info: [String: Any] = [
      "hostname": ProcessInfo.processInfo.hostName,
      "username": NSUserName(),
      "os": "macOS",
      "osDisplayVersion":
        "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
      "arch": cpu.contains("Apple") ? "arm64" : "x64",
      "cpu": cpu,
      "cpuCores": ProcessInfo.processInfo.processorCount,
      "ramTotalMb": Int(ProcessInfo.processInfo.physicalMemory / 1048576),
      "uptimeSeconds": Int(ProcessInfo.processInfo.systemUptime),
      "adapterName": primary.adapter,
      "localIp": primary.ip,
      "elevated": geteuid() == 0,
      "hasBattery": power["hasBattery"] ?? false,
      "batteryPercent": power["batteryPercent"] ?? -1,
      "powerPlugged": !(power["onBattery"] as? Bool ?? false),
    ]
    let service = IOServiceGetMatchingService(
      kIOMasterPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
    if service != 0 {
      if let uuid = IORegistryEntryCreateCFProperty(
        service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? String
      {
        info["machineId"] = uuid
      }
      IOObjectRelease(service)
    }
    return info
  }

  private func keychainProtect(_ plain: String) -> String? {
    let account = UUID().uuidString
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "ir.umbrella.app.store",
      kSecAttrAccount as String: account,
      kSecValueData as String: Data(plain.utf8),
    ]
    guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else {
      return nil
    }
    return account
  }

  private func keychainUnprotect(_ account: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "ir.umbrella.app.store",
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data
    else {
      return nil
    }
    return String(data: data, encoding: .utf8)
  }

  private func handle(
    _ call: FlutterMethodCall, result: @escaping FlutterResult
  ) {
    switch call.method {
    case "isElevated":
      result(geteuid() == 0)
    case "exePath":
      result(Bundle.main.executablePath ?? "")
    case "dataDir":
      result(NSHomeDirectory() + "/Library/Application Support/Umbrella")
    case "primaryWorkArea":
      guard let screen = NSScreen.main else {
        result(nil)
        return
      }
      result([
        "width": Double(screen.visibleFrame.width),
        "height": Double(screen.visibleFrame.height),
      ])
    case "processCpuTimeUs":
      var usage = rusage()
      getrusage(RUSAGE_SELF, &usage)
      let micros =
        Int64(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1_000_000
        + Int64(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec)
      result(micros)
    case "powerStatus":
      result(powerStatus())
    case "deviceInfo":
      result(deviceInfo())
    case "localIp":
      result(primaryInterface().ip)
    case "adapterName":
      result(primaryInterface().adapter)
    case "networkState":
      let primary = primaryInterface()
      result([
        "online": !primary.ip.isEmpty,
        "adapter": primary.adapter,
        "ip": primary.ip,
        "fingerprint": "\(primary.adapter)|\(primary.ip)",
      ])
    case "foregroundProcess":
      result(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")
    case "trayInit":
      result(trayInit())
    case "trayIcon":
      let path = argString(call, "path")
      if let button = statusItem?.button, !path.isEmpty,
        let image = NSImage(contentsOfFile: path)
      {
        image.size = NSSize(width: 18, height: 18)
        button.image = image
        result(true)
      } else {
        result(statusItem != nil)
      }
    case "trayTooltip":
      statusItem?.button?.toolTip = argString(call, "text")
      result(statusItem != nil)
    case "trayMenu":
      connectLabel = argString(call, "connectLabel")
      disconnectLabel = argString(call, "disconnectLabel")
      connected = argBool(call, "connected")
      statusItem?.menu = buildMenu()
      result(statusItem != nil)
    case "trayBalloon":
      result(
        trayBalloon(
          title: argString(call, "title"), body: argString(call, "body")))
    case "trayDestroy":
      if let item = statusItem {
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
      }
      result(true)
    case "relaunchElevated":
      guard let exe = Bundle.main.executablePath else {
        result(false)
        return
      }
      let args = ProcessInfo.processInfo.arguments.dropFirst()
        .map { shellQuote($0) }.joined(separator: " ")
      let command =
        "nohup env \(preservedEnv()) \(shellQuote(exe)) \(args) "
        + ">/dev/null 2>&1 &"
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let ok = self?.runElevated(command: command) ?? false
        DispatchQueue.main.async { result(ok) }
      }
    case "runElevated":
      let exe = argString(call, "exe")
      let extra = argString(call, "args")
      let command = shellQuote(exe) + (extra.isEmpty ? "" : " " + extra)
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let ok = self?.runElevated(command: command) ?? false
        DispatchQueue.main.async { result(ok) }
      }
    case "killSwitchEnable", "killSwitchDisable", "killSwitchActive":
      result(false)
    case "dpapiProtect":
      result(keychainProtect(argString(call, "plain")))
    case "dpapiUnprotect":
      result(keychainUnprotect(argString(call, "cipher")))
    case "capabilities":
      result([
        "platform": "macos",
        "tray": statusItem != nil,
        "elevated": geteuid() == 0,
      ])
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
