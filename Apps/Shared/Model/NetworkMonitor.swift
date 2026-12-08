import Foundation
import Network
import Observation
import RemotePlayKit

/// The device's current network path (NWPathMonitor), for the network check before connecting.
@MainActor
@Observable
final class NetworkMonitor {
    /// Nil until the first path update (arrives almost at once).
    private(set) var snapshot: NetworkSnapshot?
    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let snapshot = Self.snapshot(of: path)
            Task { @MainActor in self?.snapshot = snapshot }
        }
        monitor.start(queue: DispatchQueue(label: "psstream.network-monitor"))
    }

    nonisolated static func snapshot(of path: NWPath) -> NetworkSnapshot {
        let link: NetworkSnapshot.Link
        if path.status != .satisfied {
            link = .offline
        } else if path.usesInterfaceType(.wifi) {
            link = .wifi
        } else if path.usesInterfaceType(.cellular) {
            link = .cellular
        } else if path.usesInterfaceType(.wiredEthernet) {
            link = .wired
        } else {
            link = .other
        }
        // Tunnels (Tailscale and other VPNs) show up as "other" interfaces named utun/ipsec.
        let vpn = path.availableInterfaces.contains { $0.type == .other && ($0.name.hasPrefix("utun") || $0.name.hasPrefix("ipsec")) }
        return NetworkSnapshot(link: link, isExpensive: path.isExpensive, isConstrained: path.isConstrained, usesVPN: vpn)
    }
}
