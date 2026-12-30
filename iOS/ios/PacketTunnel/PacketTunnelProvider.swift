import Foundation
import HiddifyCore
import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
  static let appGroup = "group.ir.umbrella.vpn"
  static let configFileName = "umbrella-config.txt"

  private var platformInterface: ExtensionPlatformInterface?
  private var coreStarted = false

  private var sharedDirectory: URL {
    FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: Self.appGroup
    ) ?? FileManager.default.temporaryDirectory
  }

  override func startTunnel(
    options: [String: NSObject]?,
    completionHandler: @escaping (Error?) -> Void
  ) {
    do {
      try startCore()
      completionHandler(nil)
    } catch {
      NSLog("Umbrella tunnel start failed: \(error.localizedDescription)")
      completionHandler(error)
    }
  }

  private func startCore() throws {
    let shared = sharedDirectory
    let working = shared.appendingPathComponent("working", isDirectory: true)
    let cache = shared.appendingPathComponent("cache", isDirectory: true)
    for directory in [shared, working, cache] {
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true
      )
    }
    let configURL = shared.appendingPathComponent(Self.configFileName)
    let config = (try? String(contentsOf: configURL, encoding: .utf8)) ?? ""
    if config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      throw NSError(
        domain: "UmbrellaTunnel", code: 10,
        userInfo: [NSLocalizedDescriptionKey: "No Umbrella configuration was provided"]
      )
    }
    let platform = ExtensionPlatformInterface(self)
    platformInterface = platform
    let setup = SetupOptions(
      basePath: shared.path,
      workingDir: working.path,
      tempDir: cache.path,
      listen: "127.0.0.1:17078",
      secret: "",
      debug: false,
      mode: 4,
      fixAndroidStack: false,
      memoryLimit: 0,
      lowMemory: false,
      appVersion: Bundle.main.object(
        forInfoDictionaryKey: "CFBundleVersion"
      ) as? String ?? "",
      appMarketingVersion: Bundle.main.object(
        forInfoDictionaryKey: "CFBundleShortVersionString"
      ) as? String ?? ""
    )
    try HiddifyCore.setupWithPlatform(setup, platform)
    HiddifyCore.setMemoryLimit(true)
    try HiddifyCore.start(configURL.path, config)
    coreStarted = true
  }

  override func stopTunnel(
    with reason: NEProviderStopReason,
    completionHandler: @escaping () -> Void
  ) {
    if coreStarted {
      HiddifyCore.close(4)
      coreStarted = false
    }
    platformInterface = nil
    completionHandler()
  }

  override func handleAppMessage(_ messageData: Data) async -> Data? {
    let command = String(data: messageData, encoding: .utf8) ?? ""
    if command == "status" {
      let payload: [String: Any] = [
        "running": coreStarted,
        "coreVersion": HiddifyCore.version(),
      ]
      return try? JSONSerialization.data(withJSONObject: payload)
    }
    return messageData
  }

  override func sleep(completionHandler: @escaping () -> Void) {
    HiddifyCore.pause()
    completionHandler()
  }

  override func wake() {
    HiddifyCore.wakeNow()
  }
}
