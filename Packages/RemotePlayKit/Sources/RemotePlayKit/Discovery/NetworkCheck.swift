import Foundation

/// What the device's network looks like right before connecting (the app fills it from NWPathMonitor).
public struct NetworkSnapshot: Sendable, Equatable {
    public enum Link: Sendable, Equatable { case wifi, cellular, wired, other, offline }

    public var link: Link
    /// Cellular or a personal hotspot: data may cost money.
    public var isExpensive: Bool
    /// Low Data Mode.
    public var isConstrained: Bool
    /// A VPN/tunnel (Tailscale) is up.
    public var usesVPN: Bool

    public init(link: Link, isExpensive: Bool = false, isConstrained: Bool = false, usesVPN: Bool = false) {
        self.link = link
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
        self.usesVPN = usesVPN
    }

    /// "Wi-Fi", "Cellular · VPN" and so on.
    public var title: String {
        let base =
            switch link {
            case .wifi: "Wi-Fi"
            case .cellular: "Cellular"
            case .wired: "Wired"
            case .other: "Network"
            case .offline: "Offline"
            }
        return usesVPN && link != .offline ? base + " · VPN" : base
    }

    /// One warning for the connect screen, or nil when the network looks fine. Never blocks connecting.
    /// `awayMode`: this connection will use Away mode (the console is reached through a VPN).
    public func warning(awayMode: Bool) -> String? {
        if link == .offline { return "No network connection." }
        if link == .cellular && !awayMode {
            return "You're on cellular. Your console can only be reached from here through a VPN with Away mode."
        }
        if isConstrained { return "Low Data Mode is on, so the stream may stutter." }
        if link == .cellular { return "Streaming over cellular uses a lot of data (about 7 GB an hour at 15 Mb/s)." }
        if isExpensive { return "This network may charge for data (personal hotspot?)." }
        return nil
    }
}
