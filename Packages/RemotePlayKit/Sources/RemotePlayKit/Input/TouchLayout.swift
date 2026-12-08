import Foundation

/// A player's arrangement of the on-screen controls, saved per console (UX_SPEC §3.7, Phase 3).
/// Offsets are fractions of the controls area, so a layout survives rotation and fold/unfold.
public struct TouchLayout: Sendable, Hashable, Codable {
    /// The groups that move together.
    public enum Control: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
        case leftShoulders, rightShoulders, system, dpad, faceButtons, l3, r3
        public var id: Self { self }
        public var title: String {
            switch self {
            case .leftShoulders: "L1 / L2"
            case .rightShoulders: "R1 / R2"
            case .system: "Options, Create, Home, touchpad"
            case .dpad: "D-pad"
            case .faceButtons: "Face buttons"
            case .l3: "L3"
            case .r3: "R3"
            }
        }
    }

    public struct Placement: Sendable, Hashable, Codable {
        /// Fraction of the controls area's width / height, -1...1.
        public var dx: Double = 0
        public var dy: Double = 0
        public var scale: Double = 1
        public var hidden = false
        public init() {}
    }

    public static let scaleRange = 0.6...1.8

    private var placements: [Control: Placement] = [:]

    public init() {}

    public var isDefault: Bool { placements.values.allSatisfy { $0 == Placement() } }

    public func placement(_ control: Control) -> Placement { placements[control] ?? Placement() }

    /// Moves by a translation given as fractions of the area. Clamped so nothing leaves the screen for good.
    public mutating func move(_ control: Control, byFraction dx: Double, _ dy: Double) {
        var p = placement(control)
        p.dx = Self.clamp(p.dx + dx, -1...1, fallback: p.dx)
        p.dy = Self.clamp(p.dy + dy, -1...1, fallback: p.dy)
        placements[control] = p
    }

    public mutating func setScale(_ control: Control, _ scale: Double) {
        var p = placement(control)
        p.scale = Self.clamp(scale, Self.scaleRange, fallback: p.scale)
        placements[control] = p
    }

    public mutating func toggleHidden(_ control: Control) {
        var p = placement(control)
        p.hidden.toggle()
        placements[control] = p
    }

    public mutating func reset() { placements = [:] }

    /// Back to the default spot, size and visibility for one control.
    public mutating func reset(_ control: Control) { placements[control] = nil }

    public func isDefault(_ control: Control) -> Bool { placement(control) == Placement() }

    /// Moves `p` the least needed so the control stays fully inside `area`. `home` is its frame at no
    /// offset and scale 1, in the area's coordinates; scaling is about its centre. A control larger than
    /// the area is centred on that axis.
    public static func clamped(_ p: Placement, home: CGRect, area: CGSize) -> Placement {
        guard area.width > 0, area.height > 0, home.width.isFinite, home.height.isFinite else { return p }
        func axis(_ d: Double, mid: Double, size: Double, extent: Double) -> Double {
            let half = size * p.scale / 2
            let low = (half - mid) / extent, high = (extent - half - mid) / extent
            return low > high ? (low + high) / 2 : min(max(d, low), high)
        }
        var out = p
        out.dx = axis(p.dx, mid: home.midX, size: home.width, extent: area.width)
        out.dy = axis(p.dy, mid: home.midY, size: home.height, extent: area.height)
        return out
    }

    /// Gestures can hand over NaN (a zero-size area); that keeps the old value's default instead.
    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, fallback: Double = 0) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}

/// Away mode (small packets for Tailscale/VPN). A console's own choice wins; Auto falls back to the
/// global setting, whose Auto means "marked VPN, or not on any local subnet".
public enum AwayMode {
    public static func isOn(global: AutoSwitch, console: AutoSwitch, markedVPN: Bool, isLocal: Bool) -> Bool {
        switch console {
        case .on: true
        case .off: false
        case .auto: global.resolve(automatic: markedVPN || !isLocal)
        }
    }
}

/// Stream layout decisions that depend only on the window size (iPhone Duo, CLAUDE.md device notes).
public enum StreamLayout {
    /// The Duo's cover screen (466×678 pt measured on the simulator) is a small, squat portrait window:
    /// short side under 500 pt and an aspect between 0.6 and 0.8. Ordinary iPhones are about 0.46,
    /// iPad mini is 0.66 but 744 pt wide, the inner screen is about 1.4:1.
    public static func isCoverScreen(_ size: CGSize) -> Bool {
        let short = min(size.width, size.height), long = max(size.width, size.height)
        guard short > 0, size.height > size.width else { return false }
        return short < 500 && (0.6...0.8).contains(short / long)
    }
}
