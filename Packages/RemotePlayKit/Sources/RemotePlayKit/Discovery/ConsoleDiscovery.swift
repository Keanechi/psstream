import Foundation

/// A console seen on the local network. Fields are what any discovery reply must give us
/// to fill a console card (UX_SPEC §3.2). The wire format is still unknown: docs/protocol, D1–D3.
public struct DiscoveredConsole: Sendable, Hashable {
    /// Stable identifier the console reports, used to match it across scans.
    public var hostID: String
    public var name: String
    public var model: ConsoleModel
    public var address: HostAddress
    public var isResting: Bool

    public init(hostID: String, name: String, model: ConsoleModel, address: HostAddress, isResting: Bool) {
        self.hostID = hostID
        self.name = name
        self.model = model
        self.address = address
        self.isResting = isResting
    }
}

/// Finds consoles. `LANDiscovery` is the real one; tests and previews can swap in others.
public protocol ConsoleDiscovering: Sendable {
    /// One scan: returns every console that answered within `timeout`. `targets` are saved
    /// consoles to probe directly (unicast), which also reaches consoles over a VPN.
    func scan(timeout: Duration, targets: [HostAddress]) async throws -> [DiscoveredConsole]
}

/// Finds nothing. For tests and previews.
public struct UnavailableDiscovery: ConsoleDiscovering {
    public init() {}
    public func scan(timeout: Duration, targets: [HostAddress]) async throws -> [DiscoveredConsole] {
        try await Task.sleep(for: timeout)
        return []
    }
}
