import Foundation

/// Per-stage latency samples for one window (about a second), summarised as p50/p95. Pure and clock-free:
/// callers record milliseconds and call `drain` when the window ends.
public struct LatencyBreakdown: Sendable {
    public enum Stage: Int, CaseIterable, Sendable {
        /// First packet of a frame → frame fully reassembled.
        case assembly
        /// Reassembled → decoded (queue hop plus VideoToolbox).
        case decode
        /// Decoded → on screen (Metal present time). Metal renderer only.
        case present
        /// First packet → on screen. Metal renderer only.
        case total
        /// Input event on the input queue → packet handed to the socket.
        case input
    }

    public struct Percentiles: Sendable, Equatable {
        public var p50: Double = 0
        public var p95: Double = 0
        public var count = 0
        public init(p50: Double = 0, p95: Double = 0, count: Int = 0) {
            self.p50 = p50
            self.p95 = p95
            self.count = count
        }
    }

    public struct Summary: Sendable, Equatable {
        public var stages: [Percentiles] = Array(repeating: Percentiles(), count: Stage.allCases.count)
        /// Measured from display-link ticks, 0 when no ticks came in.
        public var refreshHz: Double = 0
        public init() {}
        public subscript(_ stage: Stage) -> Percentiles { stages[stage.rawValue] }
    }

    private var samples: [[Double]] = Array(repeating: [], count: Stage.allCases.count)
    private var tickIntervals: [Double] = []

    public init() {}

    public mutating func record(_ stage: Stage, ms: Double) {
        guard ms.isFinite, ms >= 0 else { return }
        samples[stage.rawValue].append(ms)
    }

    /// Time between two display-link ticks.
    public mutating func recordTick(intervalMs: Double) {
        guard intervalMs > 0, intervalMs < 100 else { return }
        tickIntervals.append(intervalMs)
    }

    /// The window's summary; starts a new window.
    public mutating func drain() -> Summary {
        var summary = Summary()
        for stage in Stage.allCases {
            let sorted = samples[stage.rawValue].sorted()
            summary.stages[stage.rawValue] = Percentiles(
                p50: Self.percentile(sorted, 0.5), p95: Self.percentile(sorted, 0.95), count: sorted.count)
            samples[stage.rawValue].removeAll(keepingCapacity: true)
        }
        let median = Self.percentile(tickIntervals.sorted(), 0.5)
        summary.refreshHz = median > 0 ? 1000 / median : 0
        tickIntervals.removeAll(keepingCapacity: true)
        return summary
    }

    /// Nearest-rank percentile of sorted values, 0 when empty.
    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let rank = Int((p * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }
}
