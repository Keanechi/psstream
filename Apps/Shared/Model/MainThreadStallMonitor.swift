import Foundation
import Synchronization

/// Measures how long the main thread takes to answer: a background timer pings it every 20 ms and records
/// the delay. A stall is an answer later than one 60 Hz frame (16 ms). Cheap, so it runs in every build
/// while a stream is up. Shown as "UI stall" in the stats overlay and logged once a second when one happened.
final class MainThreadStallMonitor: Sendable {
    static let shared = MainThreadStallMonitor()
    static let thresholdMs = 16.0

    struct Snapshot: Sendable {
        /// Worst main-thread delay in the last full second.
        var lastSecondMaxMs: Double = 0
        /// Stalls since the monitor started.
        var count = 0
    }

    private struct State {
        /// Stream views that asked for it. A reconnect can show the new view before the old one leaves.
        var users = 0
        var timer: (any DispatchSourceTimer)?
        var pingSentAt: Double?
        var secondStartedAt: Double = 0
        var secondMaxMs: Double = 0
        var secondCount = 0
        var snapshot = Snapshot()
    }

    private let queue = DispatchQueue(label: "com.keanechi.psstream.stall-monitor", qos: .utility)
    private let state = Mutex(State())

    var snapshot: Snapshot { state.withLock { $0.snapshot } }

    func start() {
        state.withLock { s in
            s.users += 1
            guard s.timer == nil else { return }
            s.snapshot = Snapshot()
            s.secondStartedAt = Self.now
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(2))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            s.timer = timer
        }
    }

    func stop() {
        state.withLock { s in
            s.users = max(0, s.users - 1)
            guard s.users == 0 else { return }
            s.timer?.cancel()
            s.timer = nil
            s.pingSentAt = nil
        }
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private func tick() {
        let now = Self.now
        let log: (max: Double, count: Int, total: Int)? = state.withLock { s in
            // One ping in flight at a time: a long stall is measured once, when main finally answers.
            if s.pingSentAt == nil {
                s.pingSentAt = now
                DispatchQueue.main.async { [weak self] in self?.answered() }
            }
            guard now - s.secondStartedAt >= 1 else { return nil }
            s.secondStartedAt = now
            s.snapshot.lastSecondMaxMs = s.secondMaxMs
            defer { s.secondMaxMs = 0; s.secondCount = 0 }
            return s.secondCount > 0 ? (s.secondMaxMs, s.secondCount, s.snapshot.count) : nil
        }
        if let log {
            print(String(format: "[psstream] ui stall 1s: max %.0f ms, %d stalls (%d total)", log.max, log.count, log.total))
        }
    }

    private func answered() {
        let now = Self.now
        state.withLock { s in
            guard let sent = s.pingSentAt else { return }
            s.pingSentAt = nil
            let ms = (now - sent) * 1000
            s.secondMaxMs = max(s.secondMaxMs, ms)
            if ms > Self.thresholdMs {
                s.secondCount += 1
                s.snapshot.count += 1
            }
        }
    }
}
