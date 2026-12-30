import Foundation
import HiddifyCore
import Network
import NetworkExtension
import UserNotifications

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
        addresses: options.inet4Address.map(\.address),
        subnetMasks: options.inet4Address.map(\.mask)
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
          addresses: options.inet6Address.map(\.address),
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
        settings.dnsSettings = NEDNSSettings(servers: dnsServers)
      }
    }
    if options.httpProxyEnabled {
      let proxy = NEProxySettings()
      let server = NEProxyServer(
        address: options.httpProxyServer,
        port: Int(options.httpProxyServerPort)
      )
      proxy.httpServer = server
      proxy.httpsServer = server
      proxy.httpEnabled = true
      proxy.httpsEnabled = true
      proxy.exceptionList = options.httpProxyBypassDomain
      proxy.matchDomains = options.httpProxyMatchDomain
      settings.proxySettings = proxy
    }
    try await tunnel.setTunnelNetworkSettings(settings)
    if let fd = tunnel.packetFlow.value(forKeyPath: "socket.fileDescriptor") as? Int32 {
      return fd
    }
    let fd = HiddifyCore.getTunnelFileDescriptor()
    if fd != -1 {
      return fd
    }
    throw NSError(domain: "UmbrellaTunnel", code: 2,
                  userInfo: [NSLocalizedDescriptionKey: "Missing tunnel file descriptor"])
  }

  func usePlatformAutoDetectInterfaceControl() -> Bool { false }
  func autoDetectInterfaceControl(_ fd: Int32) throws {}

  func findConnectionOwner(
    _ ipProtocol: Int32, _ sourceAddress: String, _ sourcePort: Int32,
    _ destinationAddress: String, _ destinationPort: Int32
  ) throws -> ConnectionOwner {
    throw unsupported("findConnectionOwner")
  }

  func startDefaultInterfaceMonitor(_ listener: InterfaceUpdateListenerRef?) throws {
    guard let listener else { return }
    let monitor = NWPathMonitor()
    self.monitor = monitor
    let semaphore = DispatchSemaphore(value: 0)
    var first = true
    monitor.pathUpdateHandler = { [weak self] path in
      self?.report(path, to: listener)
      if first {
        first = false
        semaphore.signal()
      }
    }
    monitor.start(queue: DispatchQueue.global(qos: .utility))
    semaphore.wait()
  }

  private func report(_ path: Network.NWPath, to listener: InterfaceUpdateListenerRef) {
    let description = "\(path.status) " + path.availableInterfaces
      .map { "\($0.name)#\($0.index)" }.joined(separator: ",")
    listener.updateNetworkPath(description)
    if description == lastPath { return }
    lastPath = description
    guard path.status == .satisfied, let iface = path.availableInterfaces.first else {
      listener.updateDefaultInterface("", -1, false, false)
      return
    }
    listener.updateDefaultInterface(
      iface.name, Int32(iface.index), path.isExpensive, path.isConstrained
    )
  }

  func closeDefaultInterfaceMonitor(_ listener: InterfaceUpdateListenerRef?) throws {
    monitor?.cancel()
    monitor = nil
    lastPath = ""
  }

  func getInterfaces() throws -> [HiddifyCore.NetworkInterface] {
    guard let monitor, monitor.currentPath.status == .satisfied else { return [] }
    return monitor.currentPath.availableInterfaces.map { iface in
      let type: Int32
      switch iface.type {
      case .wifi: type = InterfaceTypeWIFI
      case .cellular: type = InterfaceTypeCellular
      case .wiredEthernet: type = InterfaceTypeEthernet
      default: type = InterfaceTypeOther
      }
      return HiddifyCore.NetworkInterface(
        index: Int32(iface.index), mtu: 0, name: iface.name, addresses: [],
        flags: 0, type: type, dnsServer: [], dnsSearchDomain: [], gateway: [],
        metered: false
      )
    }
  }

  func underNetworkExtension() -> Bool { true }
  func includeAllNetworks() -> Bool { false }
  func clearDNSCache() {}

  func readWIFIState() -> WIFIState {
    WIFIState(ssid: "", bssid: "")
  }

  func sendNotification(_ notification: HiddifyCore.Notification) throws {
    let content = UNMutableNotificationContent()
    content.title = notification.title
    content.body = notification.body
    let request = UNNotificationRequest(
      identifier: notification.identifier.isEmpty
        ? UUID().uuidString : notification.identifier,
      content: content,
      trigger: nil
    )
    UNUserNotificationCenter.current().add(request)
  }

  func cancelNotification(_ identifier: String, _ typeID: Int32) throws {
    UNUserNotificationCenter.current()
      .removePendingNotificationRequests(withIdentifiers: [identifier])
    UNUserNotificationCenter.current()
      .removeDeliveredNotifications(withIdentifiers: [identifier])
  }

  func localDNSTransport() -> (any LocalDNSTransport)? { nil }
  func systemCertificates() -> [String] { [] }
  func usePlatformShell() -> Bool { false }
  func checkPlatformShell() throws { throw unsupported("shell") }
  func lookupUser(_ username: String) throws -> PlatformUser {
    throw unsupported("lookupUser")
  }
  func openShellSession(
    _ user: PlatformUser, _ command: String, _ environ: [String], _ term: String,
    _ rows: Int32, _ cols: Int32
  ) throws -> (any ShellSession)? {
    throw unsupported("shell")
  }
  func lookupSFTPServer() throws -> String { throw unsupported("sftp") }
  func readSystemSSHHostKey() throws -> String { throw unsupported("ssh") }
  func usePlatformBridge() -> Bool { false }
  func createBridge(_ options: BridgeOptions) throws -> (any BridgeSession)? {
    throw unsupported("bridge")
  }
  func usePlatformAutoRedirect() -> Bool { false }
  func createAutoRedirect(
    _ options: Data, _ handler: AutoRedirectHandlerRef?
  ) throws -> (any AutoRedirectSession)? {
    throw unsupported("autoRedirect")
  }
  func startNeighborMonitor(_ listener: NeighborUpdateListenerRef?) throws {}
  func closeNeighborMonitor(_ listener: NeighborUpdateListenerRef?) throws {}
  func registerMyInterface(_ name: String) {}
  func tailscaleHostname() -> String { "umbrella-ios" }

  private func unsupported(_ feature: String) -> NSError {
    NSError(domain: "UmbrellaTunnel", code: 3,
            userInfo: [NSLocalizedDescriptionKey: "Not supported on iOS: \(feature)"])
  }
}
