import Foundation

public enum ConsoleModel: String, Sendable, Hashable, Codable, CaseIterable {
    case ps5
    case ps4

    /// Compatibility wording is allowed in body text (CLAUDE.md, No Sony branding).
    public var displayName: String {
        switch self {
        case .ps5: "PS5"
        case .ps4: "PS4"
        }
    }
}

/// What we last learned about a console on the network.
public enum Reachability: Sendable, Hashable, Codable {
    case ready
    case resting
    case unreachable(lastSeen: Date?)
}

public struct Console: Identifiable, Sendable, Hashable, Codable {
    public let id: UUID
    public var name: String
    public var model: ConsoleModel
    public var address: HostAddress
    /// Added by hand (Add by address) rather than found by discovery.
    public var isManual: Bool
    public var isPaired: Bool
    public var vpnMode: Bool
    public var reachability: Reachability
    /// The console's `host-id` from its last discovery reply (S-010). Nil until it has answered.
    public var hostID: String?
    /// An unconfirmed new address from discovery for a paired or manual console. Never applied
    /// automatically (replies are unauthenticated). Cleared when the console answers at its own address.
    public var suggestedAddress: HostAddress?
    /// Away mode for this console: Auto follows Settings. Stored optional so older saves decode.
    private var awayModeSetting: AutoSwitch?
    public var awayMode: AutoSwitch {
        get { awayModeSetting ?? .auto }
        set { awayModeSetting = newValue == .auto ? nil : newValue }
    }
    /// The player's touch controls arrangement on this console. Nil = default layout.
    public var touchLayout: TouchLayout?

    public init(
        id: UUID = UUID(),
        name: String,
        model: ConsoleModel,
        address: HostAddress,
        isManual: Bool = false,
        isPaired: Bool = true,
        vpnMode: Bool = false,
        reachability: Reachability = .ready,
        hostID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.address = address
        self.isManual = isManual
        self.isPaired = isPaired
        self.vpnMode = vpnMode
        self.reachability = reachability
        self.hostID = hostID
    }

    /// The pill shown on the console card. UX_SPEC §3.2 status table.
    public var badge: StatusBadge {
        if case .unreachable = reachability { return .offline }
        if !isPaired { return .pair }
        switch reachability {
        case .resting: return .resting
        case .ready: return isManual ? .remote : .ready
        case .unreachable: return .offline
        }
    }

    /// What one tap on the card does. UX_SPEC §3.2 status table.
    public var primaryAction: PrimaryAction {
        switch badge {
        case .ready, .remote: .connect
        case .resting: .wakeAndConnect
        case .pair: .pair
        case .offline: .explainOffline
        }
    }

    /// The steps the connect screen shows. UX_SPEC §3.5: Waking only appears for a resting console.
    public var connectSteps: [ConnectStep] {
        reachability == .resting
            ? [.waking, .connecting, .startingStream]
            : [.connecting, .startingStream]
    }
}

public enum StatusBadge: Sendable, Hashable, CaseIterable {
    case ready, resting, pair, offline, remote

    public var title: String {
        switch self {
        case .ready: "Ready"
        case .resting: "Resting"
        case .pair: "Pair"
        case .offline: "Offline"
        case .remote: "Remote"
        }
    }
}

public enum PrimaryAction: Sendable, Hashable {
    case connect
    case wakeAndConnect
    case pair
    case explainOffline
}

public enum ConnectStep: Sendable, Hashable, CaseIterable {
    case waking, connecting, startingStream

    public var title: String {
        switch self {
        case .waking: "Waking"
        case .connecting: "Connecting"
        case .startingStream: "Starting stream"
        }
    }

    /// How long we wait before showing the error state. UX_SPEC §3.5.
    public var timeout: Duration {
        switch self {
        case .waking: .seconds(20)
        case .connecting: .seconds(5)
        case .startingStream: .seconds(10)
        }
    }
}
