import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Real discovery: sends `SRCH` to every interface's broadcast address and to each target address,
/// about once a second, and collects replies until the timeout. docs/protocol/discovery.md.
///
/// A plain UDP socket, not Network.framework: a connected NWConnection drops replies that come
/// from a different address than it sent to, which is every reply to a broadcast.
/// On iOS, broadcast needs Apple's multicast entitlement, so there only the unicast probes of
/// saved consoles get through. Send errors are ignored per destination for that reason.
public struct LANDiscovery: ConsoleDiscovering {
    public init() {}

    public func scan(timeout: Duration, targets: [HostAddress]) async throws -> [DiscoveredConsole] {
        // ponytail: blocking poll() on a detached task; the scan is bounded by `timeout`, so
        // a cancelled scan just finishes in the background.
        try await Task.detached { try Self.run(timeout: timeout, targets: targets) }.value
    }

    public enum ScanError: Error { case socket(Int32) }

    static func run(timeout: Duration, targets: [HostAddress]) throws -> [DiscoveredConsole] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw ScanError.socket(errno) }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))

        // Replies come from an IP; map it back to the address the user saved (it may be a hostname).
        var savedByIP: [UInt32: HostAddress] = [:]
        for target in targets {
            if let ip = resolve(target) { savedByIP[ip] = target }
        }
        let destinations = Set(broadcastAddresses()).union(savedByIP.keys)

        var found: [UInt32: DiscoveredConsole] = [:]
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var nextSend = clock.now
        var buffer = [UInt8](repeating: 0, count: 2048)

        while clock.now < deadline {
            if clock.now >= nextSend {
                for ip in destinations { send(DiscoveryMessage.searchRequest, to: ip, on: fd) }
                nextSend = clock.now + .seconds(1)
            }
            let wait = min(nextSend, deadline) - clock.now
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&pfd, 1, Int32(max(1, wait / .milliseconds(1)))) > 0 else { continue }

            var from = sockaddr_in()
            var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &fromLength)
                }
            }
            guard count > 0, let reply = DiscoveryResponse(Data(buffer[..<count])) else { continue }
            let ip = from.sin_addr.s_addr
            guard let address = savedByIP[ip] ?? HostAddress(dottedQuad(ip)) else { continue }
            found[ip] = DiscoveredConsole(
                hostID: reply.hostID,
                name: reply.hostName ?? address.value,
                model: reply.model,
                address: address,
                isResting: reply.state == .standby
            )
        }
        return Array(found.values)
    }

    private static func send(_ data: Data, to ip: UInt32, on fd: Int32) {
        var to = sockaddr_in()
        to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        to.sin_family = sa_family_t(AF_INET)
        to.sin_port = DiscoveryMessage.port.bigEndian
        to.sin_addr.s_addr = ip
        _ = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &to) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    /// IPv4 broadcast address of every up, non-loopback interface (network byte order).
    static func broadcastAddresses() -> [UInt32] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result: [UInt32] = []
        var cursor = list
        while let entry = cursor?.pointee {
            defer { cursor = entry.ifa_next }
            let flags = Int32(entry.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_BROADCAST != 0, flags & IFF_LOOPBACK == 0,
                  entry.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET),
                  let broadcast = entry.ifa_dstaddr else { continue }
            result.append(broadcast.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr })
        }
        return result
    }

    /// First IPv4 address for a saved console (hostnames go through the system resolver).
    static func resolve(_ address: HostAddress) -> UInt32? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(address.value, nil, &hints, &info) == 0, let first = info else { return nil }
        defer { freeaddrinfo(info) }
        return first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
    }

    static func dottedQuad(_ ip: UInt32) -> String {
        let b = withUnsafeBytes(of: ip) { Array($0) }
        return "\(b[0]).\(b[1]).\(b[2]).\(b[3])"
    }
}
