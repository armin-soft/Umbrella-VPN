import Foundation
import HiddifyCore
import Network
import NetworkExtension
import UserNotifications

private func unsupported(_ name: String) -> NSError {
  NSError(domain: "UmbrellaTunnel", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(name) is not supported on iOS"])
}

private func stringArray(_ iterator: LibboxStringIteratorProtocol?) -> [String] {
  guard let iterator else { return [] }
  var values: [String] = []
  while iterator.hasNext() {
    values.append(iterator.next())
  }
  return values
}

private func prefixArray(_ iterator: LibboxRoutePrefixIteratorProtocol?) -> [LibboxRoutePrefix] {
  guard let iterator else { return [] }
  var values: [LibboxRoutePrefix] = []
  while iterator.hasNext() {
    if let value = iterator.next() { values.append(value) }
  }
  return values
}

private final class StringIterator: NSObject, LibboxStringIteratorProtocol {
  private let values: [String]
  private var index = 0
  init(_ values: [String]) { self.values = values }
  func hasNext() -> Bool { index < values.count }
  func len() -> Int32 { Int32(values.count - index) }
  func next() -> String {
    guard index < values.count else { return "" }
    defer { index += 1 }
    return values[index]
  }
}

private final class NetworkInterfaceIterator: NSObject, LibboxNetworkInterfaceIteratorProtocol {
  private let values: [LibboxNetworkInterface]
  private var index = 0
  init(_ values: [LibboxNetworkInterface]) { self.values = values }
  func hasNext() -> Bool { index < values.count }
  func len() -> Int32 { Int32(values.count - index) }
  func next() -> LibboxNetworkInterface? {
    guard index < values.count else { return nil }
    defer { index += 1 }
    return values[index]
  }
}

final class ExtensionPlatformInterface: NSObject, LibboxPlatformInterfaceProtocol, @unchecked Sendable {
  private weak var tunnel: PacketTunnelProvider?
  private var monitor: NWPathMonitor?
  private var lastPath = ""

  init(_ tunnel: PacketTunnelProvider) {
    self.tunnel = tunnel
  }

  func openTun(_ options: LibboxTunOptionsProtocol?, ret0_: UnsafeMutablePointer<Int32>?) throws {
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
    ret0_?.pointee = try outcome.get()
  }

  private func openTunAsync(_ options: LibboxTunOptionsProtocol?) async throws -> Int32 {
    guard let tunnel else {
      throw NSError(domain: "UmbrellaTunnel", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Tunnel provider is gone"])
    }
    guard let options else { throw unsupported("openTun without options") }
    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "::1")
    if options.getAutoRoute() {
      settings.mtu = NSNumber(value: options.getMTU())
      let dnsServers = options.getDNSMode()?.value == "disabled" ? [] : stringArray(try options.getDNSServerAddress())
      let inet4Address = prefixArray(options.getInet4Address())
      let inet4RouteAddress = prefixArray(options.getInet4RouteAddress())
      let inet4RouteExcludeAddress = prefixArray(options.getInet4RouteExcludeAddress())
      let ipv4 = NEIPv4Settings(
        addresses: inet4Address.map { $0.address() },
        subnetMasks: inet4Address.map { $0.mask() }
      )
      ipv4.includedRoutes = inet4RouteAddress.isEmpty
        ? [NEIPv4Route.default()]
        : inet4RouteAddress.map { NEIPv4Route(destinationAddress: $0.address(), subnetMask: $0.mask()) }
      ipv4.excludedRoutes = inet4RouteExcludeAddress.map {
        NEIPv4Route(destinationAddress: $0.address(), subnetMask: $0.mask())
      }
      settings.ipv4Settings = ipv4
      let inet6Address = prefixArray(options.getInet6Address())
      if !inet6Address.isEmpty {
        let inet6RouteAddress = prefixArray(options.getInet6RouteAddress())
        let inet6RouteExcludeAddress = prefixArray(options.getInet6RouteExcludeAddress())
        let ipv6 = NEIPv6Settings(
          addresses: inet6Address.map { $0.address() },
          networkPrefixLengths: inet6Address.map { NSNumber(value: $0.prefix()) }
        )
        ipv6.includedRoutes = inet6RouteAddress.isEmpty
          ? [NEIPv6Route.default()]
          : inet6RouteAddress.map {
              NEIPv6Route(destinationAddress: $0.address(), networkPrefixLength: NSNumber(value: $0.prefix()))
            }
        ipv6.excludedRoutes = inet6RouteExcludeAddress.map {
          NEIPv6Route(destinationAddress: $0.address(), networkPrefixLength: NSNumber(value: $0.prefix()))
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
    return LibboxGetTunnelFileDescriptor()
  }

  func autoDetectControl(_ fd: Int32) throws {}
  func usePlatformAutoDetectControl() -> Bool { false }
  func usePlatformInterfaceFinder() -> Bool { true }
  func usePlatformNeighborResolver() -> Bool { false }
  func usePlatformShell() -> Bool { false }
  func usePlatformWIFIMonitor() -> Bool { false }
  func useProcFS() -> Bool { false }
  func includeAllNetworks() -> Bool { false }
  func clearDNSCache() {}
  func registerMyInterface(_ name: String?) {}
  func checkPlatformShell() throws { throw unsupported("platform shell") }
  func writeLog(_ message: String?) {}

  func findConnectionOwner(_ ipProtocol: Int32, sourceAddress: String?, sourcePort: Int32, destinationAddress: String?, destinationPort: Int32) throws -> LibboxConnectionOwner {
    throw unsupported("findConnectionOwner")
  }

  func createAutoRedirect(_ options: Data?, handler: (any LibboxAutoRedirectHandlerProtocol)?) throws -> any LibboxAutoRedirectSessionProtocol {
    throw unsupported("auto redirect")
  }

  func createBridge(_ options: LibboxBridgeOptions?) throws -> any LibboxBridgeSessionProtocol {
    throw unsupported("bridge")
  }

  func lookupSFTPServer() throws -> String { throw unsupported("SFTP server") }
  func lookupUser(_ username: String?) throws -> LibboxPlatformUser { throw unsupported("platform user") }
  func readSystemSSHHostKey() throws -> String { throw unsupported("SSH host key") }

  func openShellSession(_ user: LibboxPlatformUser?, command: String?, environ: (any LibboxStringIteratorProtocol)?, term: String?, rows: Int32, cols: Int32) throws -> any LibboxShellSessionProtocol {
    throw unsupported("shell session")
  }

  func localDNSTransport() -> LibboxLocalDNSTransportProtocol? { nil }

  func systemCertificates() -> LibboxStringIteratorProtocol? { StringIterator([]) }

  func wifiState() -> LibboxWIFIState? { nil }; func autoDetectInterfaceControl(_ fd: Int32) throws {}; func usePlatformAutoDetectInterfaceControl() -> Bool { false }; func sendNotification(_ notification: LibboxNotification?) throws { try send(notification) }; func readWIFIState() -> LibboxWIFIState? { nil }; func tailscaleHostname() -> String { "" }; func underNetworkExtension() -> Bool { true }; func usePlatformAutoRedirect() -> Bool { false }; func usePlatformBridge() -> Bool { false }; func lookupSFTPServer(_ error: NSErrorPointer) -> String { error?.pointee = unsupported("lookupSFTPServer"); return "" }; func readSystemSSHHostKey(_ error: NSErrorPointer) -> String { error?.pointee = unsupported("readSystemSSHHostKey"); return "" }

  func send(_ notification: LibboxNotification?) throws {
    guard let notification else { return }
    let content = UNMutableNotificationContent()
    content.title = notification.title ?? "Umbrella VPN"
    content.body = notification.body ?? ""
    if !notification.subtitle.isEmpty { let subtitle = notification.subtitle
      content.subtitle = subtitle
    }
    let request = UNNotificationRequest(identifier: notification.identifier ?? UUID().uuidString,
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

  func cancelNotification(_ identifier: String?, typeID: Int32) throws { guard let identifier else { return }
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
  }

  func getInterfaces() throws -> any LibboxNetworkInterfaceIteratorProtocol {
    var interfaces: [LibboxNetworkInterface] = []
    var addresses: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&addresses) == 0, let first = addresses else {
      return NetworkInterfaceIterator([])
    }
    defer { freeifaddrs(addresses) }
    var seen = Set<String>()
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    var index: Int32 = 0
    while let current = cursor {
      let name = String(cString: current.pointee.ifa_name)
      if !seen.contains(name) {
        seen.insert(name)
        let item = LibboxNetworkInterface()
        item.index = index
        index += 1
        item.mtu = 1500
        item.name = name
        item.flags = Int32(current.pointee.ifa_flags)
        item.type = name.hasPrefix("en") ? 1 : 0
        item.metered = false
        interfaces.append(item)
      }
      cursor = current.pointee.ifa_next
    }
    return NetworkInterfaceIterator(interfaces)
  }

  func startDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListenerProtocol?) throws {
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
        listener?.updateDefaultInterface(interface.name, interfaceIndex: Int32(interface.index),
                                         isExpensive: path.isExpensive, isConstrained: path.isConstrained)
      } else {
        listener?.updateDefaultInterface("", interfaceIndex: -1, isExpensive: false, isConstrained: false)
      }
    }
    monitor.start(queue: DispatchQueue(label: "UmbrellaPathMonitor"))
  }

  func closeDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListenerProtocol?) throws {
    monitor?.cancel()
    monitor = nil
  }

  func startNeighborMonitor(_ listener: LibboxNeighborUpdateListenerProtocol?) throws {}
  func closeNeighborMonitor(_ listener: LibboxNeighborUpdateListenerProtocol?) throws {}
}
