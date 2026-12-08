import Foundation

/// The four numbers the stats overlay shows. UX_SPEC §3.6.
public struct StreamStats: Sendable, Equatable {
    public var rttMs: Double
    public var decodeMs: Double
    /// Total frames dropped this session.
    public var droppedFrames: Int
    /// Frames dropped in the last 2 seconds. Drives the dropped-frame colour.
    public var recentDrops: Int
    public var bitrateMbps: Double
    /// First packet of a frame arriving → that frame handed to the display. Averaged over 1 s.
    public var frameLatencyMs: Double = 0
    /// The part of `frameLatencyMs` spent waiting for the frame's packets (reassembly).
    public var assemblyMs: Double = 0
    /// GPU time to draw the last frames (Metal renderer only), averaged.
    public var renderMs: Double = 0
    /// Decoded frames replaced by a newer one before a display refresh showed them (Metal renderer only).
    public var droppedAtPresent: Int = 0
    /// The last shown frame was HDR (10-bit PQ / BT.2020).
    public var hdr = false

    public init(rttMs: Double, decodeMs: Double, droppedFrames: Int, recentDrops: Int, bitrateMbps: Double) {
        self.rttMs = rttMs
        self.decodeMs = decodeMs
        self.droppedFrames = droppedFrames
        self.recentDrops = recentDrops
        self.bitrateMbps = bitrateMbps
    }

    public static let zero = StreamStats(rttMs: 0, decodeMs: 0, droppedFrames: 0, recentDrops: 0, bitrateMbps: 0)

    // Thresholds from UX_SPEC §3.6.
    // RTT and decode turn amber/red when they go *over* the threshold.
    // Drops turn amber on any recent drop and red at 6 or more in the last 2 s.
    public var rttLevel: StatLevel { .above(rttMs, warning: 40, critical: 80) }
    public var frameLatencyLevel: StatLevel { .above(frameLatencyMs, warning: 25, critical: 50) }
    public var decodeLevel: StatLevel { .above(decodeMs, warning: 8, critical: 16) }
    public var dropsLevel: StatLevel {
        if recentDrops >= 6 { return .critical }
        if recentDrops >= 1 { return .warning }
        return .normal
    }

    public var quality: ConnectionQuality {
        let levels = [rttLevel, decodeLevel, dropsLevel]
        if levels.contains(.critical) { return .poor }
        if levels.contains(.warning) { return .okay }
        return .good
    }
}

public enum StatLevel: Sendable, Equatable, Comparable {
    case normal, warning, critical

    static func above(_ value: Double, warning: Double, critical: Double) -> StatLevel {
        if value > critical { return .critical }
        if value > warning { return .warning }
        return .normal
    }
}

public enum ConnectionQuality: Sendable, Equatable {
    case good, okay, poor

    public var title: String {
        switch self {
        case .good: "Good"
        case .okay: "Okay"
        case .poor: "Poor"
        }
    }
}

/// Formats stats the same way everywhere. Monospaced digits are applied by the view.
public enum StatsFormatter {
    public static func rtt(_ ms: Double) -> String { "\(Int(ms.rounded())) ms" }
    public static func decode(_ ms: Double) -> String { String(format: "%.1f ms", ms) }
    public static func latency(_ ms: Double) -> String { String(format: "%.0f ms", ms) }
    public static func dropped(_ count: Int) -> String { "\(count)" }
    public static func bitrate(_ mbps: Double) -> String { String(format: "%.1f Mb/s", mbps) }
    public static func render(_ ms: Double) -> String { String(format: "%.2f ms", ms) }
}
