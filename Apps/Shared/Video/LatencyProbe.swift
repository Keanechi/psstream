import Foundation
import Synchronization
import RemotePlayKit

/// Collects the end-to-end latency breakdown from the threads that see each stage (network/video queue,
/// render thread, input queue). Every second the window is summarised (p50/p95 per stage), kept for the
/// stats overlay and logged as one line. A short lock per sample, never touches the main thread.
final class LatencyProbe: Sendable {
    static let shared = LatencyProbe()

    private struct State {
        var breakdown = LatencyBreakdown()
        var windowStart: Double = 0
        var lastTick: Double = 0
        var summary = LatencyBreakdown.Summary()
        var displayMaxHz = 0
        var fullScreen: Bool?
    }

    private let state = Mutex(State())

    var summary: LatencyBreakdown.Summary { state.withLock { $0.summary } }

    func record(_ stage: LatencyBreakdown.Stage, ms: Double) {
        state.withLock { $0.breakdown.record(stage, ms: ms) }
        flushIfDue()
    }

    /// One display-link tick (its target presentation time, seconds).
    func tick(at time: Double) {
        state.withLock { s in
            if s.lastTick > 0 { s.breakdown.recordTick(intervalMs: (time - s.lastTick) * 1000) }
            s.lastTick = time
        }
    }

    func setDisplay(maxHz: Int) { state.withLock { $0.displayMaxHz = maxHz } }
    func setFullScreen(_ fullScreen: Bool?) { state.withLock { $0.fullScreen = fullScreen } }

    private func flushIfDue() {
        let now = ProcessInfo.processInfo.systemUptime
        let line = state.withLock { s -> String? in
            if s.windowStart == 0 { s.windowStart = now }
            guard now - s.windowStart >= 1 else { return nil }
            s.windowStart = now
            s.summary = s.breakdown.drain()
            return Self.logLine(s.summary, maxHz: s.displayMaxHz, fullScreen: s.fullScreen)
        }
        if let line { print(line) }
    }

    static func logLine(_ s: LatencyBreakdown.Summary, maxHz: Int, fullScreen: Bool?) -> String {
        func stage(_ name: String, _ stage: LatencyBreakdown.Stage) -> String {
            let p = s[stage]
            return p.count == 0 ? "\(name) -" : String(format: "\(name) %.1f/%.1f", p.p50, p.p95)
        }
        let fs = fullScreen.map { $0 ? "yes" : "no" } ?? "?"
        let stages = [stage("assembly", .assembly), stage("decode", .decode), stage("present", .present), stage("total", .total)]
        return "[psstream] stages p50/p95 ms: " + stages.joined(separator: ", ")
            + " (\(s[.total].count) shown/\(s[.decode].count) decoded), \(stage("input", .input)) (\(s[.input].count))"
            + String(format: ", display %.0f Hz (max %d), full screen %@", s.refreshHz, maxHz, fs)
    }
}
