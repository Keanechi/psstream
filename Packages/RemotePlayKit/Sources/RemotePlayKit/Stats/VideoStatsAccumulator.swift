import Foundation

/// Turns per-frame events into the numbers the stats overlay shows (UX_SPEC §3.6).
/// Pure and clock-free: callers pass the time in seconds, so tests can drive it.
public struct VideoStatsAccumulator: Sendable {
    private struct Frame: Sendable {
        let time: Double
        let bytes: Int
        let decodeMs: Double
        var latencyMs: Double = 0
        var assemblyMs: Double = 0
    }

    private var frames: [Frame] = []
    private var drops: [Double] = []
    public private(set) var totalDrops = 0

    /// Bitrate and decode time average over this window.
    public static let averagingWindow: Double = 1
    /// UX_SPEC §3.6: dropped-frame colour uses the last 2 s.
    public static let dropWindow: Double = 2

    public init() {}

    public mutating func recordFrame(bytes: Int, decodeMs: Double, at time: Double, latencyMs: Double = 0, assemblyMs: Double = 0) {
        frames.append(Frame(time: time, bytes: bytes, decodeMs: decodeMs, latencyMs: latencyMs, assemblyMs: assemblyMs))
        trim(before: time)
    }

    public mutating func recordDrop(at time: Double) {
        drops.append(time)
        totalDrops += 1
        trim(before: time)
    }

    public func snapshot(at time: Double, rttMs: Double) -> StreamStats {
        let recent = frames.filter { $0.time > time - Self.averagingWindow }
        let bits = Double(recent.reduce(0) { $0 + $1.bytes }) * 8
        let decode = recent.isEmpty ? 0 : recent.reduce(0) { $0 + $1.decodeMs } / Double(recent.count)
        var stats = StreamStats(
            rttMs: rttMs,
            decodeMs: decode,
            droppedFrames: totalDrops,
            recentDrops: drops.filter { $0 > time - Self.dropWindow }.count,
            bitrateMbps: bits / Self.averagingWindow / 1_000_000
        )
        if !recent.isEmpty {
            stats.frameLatencyMs = recent.reduce(0) { $0 + $1.latencyMs } / Double(recent.count)
            stats.assemblyMs = recent.reduce(0) { $0 + $1.assemblyMs } / Double(recent.count)
        }
        return stats
    }

    private mutating func trim(before time: Double) {
        let keep = max(Self.averagingWindow, Self.dropWindow)
        frames.removeAll { $0.time <= time - keep }
        drops.removeAll { $0 <= time - keep }
    }
}
