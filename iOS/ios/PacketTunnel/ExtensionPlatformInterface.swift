import Foundation
import HiddifyCore
import Network
import NetworkExtension
import UserNotifications

private func unsupported(_ name: String) -> NSError {
  NSError(domain: "UmbrellaTunnel", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(name) is not supported on iOS"])
}

final class ExtensionPlatformInterface: NSObject, PlatformInterface, @unchecked Sendable {
  private weak var tunnel: PacketTunnelProvider?
  private var monitor: NWPathMonitor?
  private var lastPath = ""

  init(_ tunnel: PacketTunnelProvider) {
    self.tunnel = tunnel
  }

  func openTun(_ options: TunOptions) throws -> Int32 {
    let semaphore = DispatchSemaphore(value: 0)
    var outcome: Result<Int32, Error>!
    Task {
      do {
        outcome = .success(try await self.openTunAsync(options))
      } catch {
        outcome = .failure(error)
      }
      semaphore.signal()
    }
    semaphore.wait()
    return try outcome.get()
  }

  private func openTunAsync(_ options: TunOptions) async throws -> Int32 {
    guard let tunnel else {
      throw NSError(domain: "UmbrellaTunnel", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Tunnel provider is gone"])
    }
    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "::1")
    if options.autoRoute {
      settings.mtu = NSNumber(value: options.mtu)
      let dnsServers = options.dnsMode == DNSModeDisabled ? [] : options.dnsServerAddress
      let ipv4 = NEIPv4Settings(
        addresses: options.inet4Address.map { $0.address },
        subnetMasks: options.inet4Address.map { $0.mask }
      )
      ipv4.includedRoutes = options.inet4RouteAddress.isEmpty
        ? [NEIPv4Route.default()]
        : options.inet4RouteAddress.map {
            NEIPv4Route(destinationAddress: $0.address, subnetMask: $0.mask)
          }
      ipv4.excludedRoutes = options.inet4RouteExcludeAddress.map {
        NEIPv4Route(destinationAddress: $0.address, subnetMask: $0.mask)
      }
      settings.ipv4Settings = ipv4
      if !options.inet6Address.isEmpty {
        let ipv6 = NEIPv6Settings(
          addresses: options.inet6Address.map { $0.address },
          networkPrefixLengths: options.inet6Address.map { NSNumber(value: $0.prefix) }
        )
        ipv6.includedRoutes = options.inet6RouteAddress.isEmpty
          ? [NEIPv6Route.default()]
          : options.inet6RouteAddress.map {
              NEIPv6Route(destinationAddress: $0.address,
                          networkPrefixLength: NSNumber(value: $0.prefix))
            }
        ipv6.excludedRoutes = options.inet6RouteExcludeAddress.map {
          NEIPv6Route(destinationAddress: $0.address,
                      networkPrefixLength: NSNumber(value: $0.prefix))
        }
        settings.ipv6Settings = ipv6
      }
      if !dnsServers.isEmpty {
        let dns = NEDNSSettings(servers: dnsServers)
        dns.matchDomains = [""]
        settings.dnsSettings = dns
      }
    }
    try await tunnel.setTunnelNetworkSettings(settings)
    if let tunFd = tunnel.packetFlow.value(forKeyPath: "socket.fileDescriptor") as? Int32 {
      return tunFd
    }
    let tunFd = HiddifyCore.getTunnelFileDescriptor()
    if tunFd != -1 {
      return tunFd
    }
    throw NSError(domain: "UmbrellaTunnel", code: 3,
                  userInfo: [NSLocalizedDescriptionKey: "Missing tunnel file descriptor"])
  }

  func autoDetectInterfaceControl(_ fd: Int32) throws {}
  func usePlatformAutoDetectInterfaceControl() -> Bool { false }
  func usePlatformShell() -> Bool { false }
  func includeAllNetworks() -> Bool { false }
  func underAppStore() -> Bool { false }
  func clearDNSCache() {}
  func registerMyInterface(_ name: String) {}
  func checkPlatformShell() throws { throw unsupported("platform shell") }

  func findConnectionOwner(_ ipProtocol: Int32, _ sourceAddress: String, _ sourcePort: Int32,
                           _ destinationAddress: String, _ destinationPort: Int32) throws -> ConnectionOwner {
    throw unsupported("findConnectionOwner")
  }

  func createAutoRedirect(_ options: Data, _ handler: AutoRedirectHandlerRef?) throws -> (any AutoRedirectSession)? {
    throw unsupported("auto redirect")
  }

  func createBridge(_ options: BridgeOptions) throws -> (any BridgeSession)? {
    throw unsupported("bridge")
  }

  func lookupSFTPServer() throws -> String { throw unsupported("SFTP server") }
  func lookupUser(_ username: String) throws -> PlatformUser { throw unsupported("platform user") }
  func readSystemSSHHostKey() throws -> String { throw unsupported("SSH host key") }

  func openShellSession(_ user: PlatformUser, _ command: String, _ environ: [String],
                        _ term: String, _ rows: Int32, _ cols: Int32) throws -> (any ShellSession)? {
    throw unsupported("shell session")
  }

  func localDNSTransport() -> (any LocalDNSTransport)? { nil }
  func systemCertificates() -> [String] { [] }
  func readWIFIState() -> WIFIState { WIFIState(ssid: "", bssid: "") }
  func tailscaleHostname() -> String { "" }
  func underNetworkExtension() -> Bool { true }
  func usePlatformAutoRedirect() -> Bool { false }
  func usePlatformBridge() -> Bool { false }

  func sendNotification(_ notification: Notification) throws {
    let content = UNMutableNotificationContent()
    content.title = notification.title.isEmpty ? "Umbrella VPN" : notification.title
    content.body = notification.body
    if !notification.subtitle.isEmpty {
      content.subtitle = notification.subtitle
    }
    let request = UNNotificationRequest(
      identifier: notification.identifier.isEmpty ? UUID().uuidString : notification.identifier,
      content: content, trigger: nil)
    let semaphore = DispatchSemaphore(value: 0)
    var failure: Error?
    UNUserNotificationCenter.current().add(request) { error in
      failure = error
      semaphore.signal()
    }
    semaphore.wait()
    if let failure { throw failure }
  }

  func cancelNotification(_ identifier: String, _ typeID: Int32) throws {
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
  }

  func getInterfaces() throws -> [NetworkInterface] {
    var interfaces: [NetworkInterface] = []
    var addresses: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&addresses) == 0, let first = addresses else {
      return []
    }
    defer { freeifaddrs(addresses) }
    var seen = Set<String>()
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    var index: Int32 = 0
    while let current = cursor {
      let name = String(cString: current.pointee.ifa_name)
      if !seen.contains(name) {
        seen.insert(name)
        interfaces.append(NetworkInterface(
          index: index, mtu: 1500, name: name, addresses: [],
          flags: Int32(current.pointee.ifa_flags),
          type: name.hasPrefix("en") ? InterfaceTypeWIFI : InterfaceTypeOther,
          dnsServer: [], dnsSearchDomain: [], gateway: [], metered: false))
        index += 1
      }
      cursor = current.pointee.ifa_next
    }
    return interfaces
  }

  func startDefaultInterfaceMonitor(_ listener: InterfaceUpdateListenerRef?) throws {
    monitor?.cancel()
    let monitor = NWPathMonitor()
    self.monitor = monitor
    monitor.pathUpdateHandler = { [weak self] path in
      guard let self else { return }
      let name = path.availableInterfaces.first?.name ?? ""
      let key = "\(path.status)-\(name)"
      guard key != self.lastPath else { return }
      self.lastPath = key
      if path.status == .satisfied, let interface = path.availableInterfaces.first {
        listener?.updateDefaultInterface(interface.name, Int32(interface.index),
                                         path.isExpensive, path.isConstrained)
      } else {
        listener?.updateDefaultInterface("", -1, false, false)
      }
    }
    monitor.start(queue: DispatchQueue(label: "UmbrellaPathMonitor"))
  }

  func closeDefaultInterfaceMonitor(_ listener: InterfaceUpdateListenerRef?) throws {
    monitor?.cancel()
    monitor = nil
  }

  func startNeighborMonitor(_ listener: NeighborUpdateListenerRef?) throws {}
  func closeNeighborMonitor(_ listener: NeighborUpdateListenerRef?) throws {}
}
