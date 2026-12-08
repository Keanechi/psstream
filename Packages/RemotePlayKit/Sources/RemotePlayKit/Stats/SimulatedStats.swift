import Foundation

/// Fake but plausible stats for the M0 test pattern, so the overlay and quality badge
/// can be checked before there is a real stream. Deterministic for a given time.
public enum SimulatedStats {
    public static func at(seconds t: Double) -> StreamStats {
        let rtt = 6 + 2 * sin(t * 0.9) + (sin(t * 0.13) > 0.97 ? 50 : 0)
        let decode = 3.1 + 0.6 * sin(t * 1.7)
        let bitrate = 24.8 + 2.5 * sin(t * 0.4)
        let drops = Int(max(0, (t / 37).rounded(.down)))
        return StreamStats(
            rttMs: rtt,
            decodeMs: decode,
            droppedFrames: drops,
            recentDrops: 0,
            bitrateMbps: bitrate
        )
    }
}
