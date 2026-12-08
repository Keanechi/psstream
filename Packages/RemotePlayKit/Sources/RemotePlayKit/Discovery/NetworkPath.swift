import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Is a console on the same local network, or reached some other way (Tailscale subnet route, VPN)?
/// Decides VPN mode (CLAUDE.md, Tailscale): only the console's address and the device's own interfaces count.
public enum NetworkPath {
    /// An IPv4 interface: address and netmask in host byte order.
    public struct Interface: Sendable, Equatable {
        public var name: String
        public var address: UInt32
        public var netmask: UInt32
        public init(name: String, address: UInt32, netmask: UInt32) {
            self.name = name; self.address = address; self.netmask = netmask
        }
        /// Tunnels (Tailscale and other VPNs use utun/ipsec) and loopback never count as "local".
        var isTunnelOrLoopback: Bool { ["utun", "ipsec", "lo", "ppp", "gif", "stf"].contains { name.hasPrefix($0) } }
    }

    /// True if `ip` (host byte order) is inside the subnet of a non-tunnel interface.
    public static func isLocal(_ ip: UInt32, interfaces: [Interface]) -> Bool {
        interfaces.contains { !$0.isTunnelOrLoopback && $0.netmask != 0 && ($0.address & $0.netmask) == (ip & $0.netmask) }
    }

    /// Resolves `address` and checks it against this device's interfaces. Unresolvable counts as remote.
    public static func isLocal(_ address: HostAddress) -> Bool {
        guard let ip = LANDiscovery.resolve(address) else { return false }
        return isLocal(UInt32(bigEndian: ip), interfaces: interfaces())
    }

    public static func interfaces() -> [Interface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var out: [Interface] = []
        var cursor = list
        while let entry = cursor?.pointee {
            defer { cursor = entry.ifa_next }
            guard Int32(entry.ifa_flags) & IFF_UP != 0, entry.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET),
                  let addr = entry.ifa_addr, let mask = entry.ifa_netmask else { continue }
            let a = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let m = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            out.append(Interface(name: String(cString: entry.ifa_name), address: a, netmask: m))
        }
        return out
    }
}
