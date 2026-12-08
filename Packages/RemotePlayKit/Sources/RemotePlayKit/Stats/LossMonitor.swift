import Foundation

/// Watches frame loss once a second and decides when to suggest a lower quality. The console adapts
/// its bitrate from our congestion reports, but resolution and starting bitrate only change with a new
/// session (S-019 1.3), so this offers a reconnect one preset down.
public struct LossMonitor: Sendable {
    /// Share of frames lost in a sample that counts as bad.
    public var threshold: Double
    /// Bad samples in a row before suggesting.
    public var sustain: Int
    /// Fewer frames than this in a sample says nothing (start-up, background).
    public var minFrames: Int

    /// Loss in the last sample, 0...1.
    public private(set) var lossRate: Double = 0
    private var last: (lost: Int, assembled: Int)?
    private var badRun = 0
    /// After a suggestion, wait for a clean sample before suggesting again.
    private var armed = true

    public init(threshold: Double = 0.05, sustain: Int = 5, minFrames: Int = 10) {
        self.threshold = threshold
        self.sustain = sustain
        self.minFrames = minFrames
    }

    /// Feed the session's running totals. True exactly when a suggestion should appear.
    public mutating func sample(framesLost lost: Int, framesAssembled assembled: Int) -> Bool {
        defer { last = (lost, assembled) }
        guard let last else { return false }
        let newLost = max(0, lost - last.lost), newBuilt = max(0, assembled - last.assembled)
        let total = newLost + newBuilt
        guard total >= minFrames else { return false }
        lossRate = Double(newLost) / Double(total)
        guard lossRate > threshold else {
            badRun = 0
            armed = true
            return false
        }
        badRun += 1
        guard armed, badRun >= sustain else { return false }
        armed = false
        return true
    }
}

extension StreamSettings {
    /// One step down for a struggling connection: the next lower bitrate preset, then 720p.
    /// Nil when already at the bottom (720p at 5 Mb/s).
    public func loweredForLoss() -> StreamSettings? {
        let current = launchSpec.bitrateKbps
        var lower = self
        if let next = Bitrate.allCases.filter({ $0 != .automatic && $0.rawValue < current }).max(by: { $0.rawValue < $1.rawValue }) {
            lower.bitrate = next
            return lower
        }
        guard launchSpec.height > 720 else { return nil }
        lower.quality = .p720
        return lower
    }
}
