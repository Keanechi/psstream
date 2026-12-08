import Foundation

/// Decides when console audio starts playing and when it drops a packet.
///
/// Starting playback on the very first 10 ms packet means the next one has to arrive within 10 ms,
/// which network jitter rarely allows, so the output runs dry and crackles. The gate holds playback
/// until `prime` buffers are queued, pauses again if the queue runs dry, and caps the queue at
/// `limit` so audio can't drift behind the picture.
///
/// It adapts to the network: each time the queue runs dry, `prime` grows by one buffer (up to
/// `maxPrime`), so a link with regular hitches (e.g. Wi-Fi scanning on a Mac) settles on a buffer
/// that rides them out. After `relaxAfter` buffers in a row play without running dry, it shrinks
/// again by one. The first buffer after silence or after a drop is faded in so the seam doesn't click.
public struct PlayoutGate: Sendable, Equatable {
    public enum Action: Equatable, Sendable {
        /// The queue is full: skip this packet.
        case drop
        /// Schedule it. `startPlayback`: enough is queued, start (or resume) the player now.
        /// `fadeIn`: first buffer after silence or a drop, ramp it in so it doesn't click.
        case schedule(startPlayback: Bool, fadeIn: Bool)
    }

    public let minPrime: Int
    public let maxPrime: Int
    /// Extra buffers allowed above `prime` before packets are dropped, capped by `maxQueue`.
    public let headroom: Int
    public let relaxAfter: Int
    /// Hard cap on `limit`, whatever `prime` has grown to (default 8 × 10 ms = 80 ms), so audio can't lag the
    /// picture. `limit` never goes below `prime`, or playback could never start.
    public let maxQueue: Int
    public private(set) var prime: Int
    public private(set) var queued = 0
    public private(set) var playing = false
    public private(set) var underruns = 0
    private var pendingFade = true
    private var smoothRun = 0

    public var limit: Int { max(prime, min(prime + headroom, maxQueue)) }

    public init(prime: Int = 3, maxPrime: Int = 8, headroom: Int = 5, relaxAfter: Int = 3000, maxQueue: Int = 8) {
        precondition(prime >= 1 && maxPrime >= prime && headroom >= 0 && relaxAfter > 0)
        self.maxQueue = maxQueue
        self.minPrime = prime
        self.maxPrime = maxPrime
        self.headroom = headroom
        self.relaxAfter = relaxAfter
        self.prime = prime
    }

    /// A decoded buffer is ready.
    public mutating func offer() -> Action {
        guard queued < limit else {
            pendingFade = true
            return .drop
        }
        queued += 1
        let fadeIn = pendingFade
        pendingFade = false
        let start = !playing && queued >= prime
        if start { playing = true }
        return .schedule(startPlayback: start, fadeIn: fadeIn)
    }

    /// A scheduled buffer finished playing. True when the queue ran dry and playback should pause to re-prime.
    public mutating func finished() -> Bool {
        queued = max(0, queued - 1)
        guard playing else { return false }
        guard queued == 0 else {
            smoothRun += 1
            if smoothRun >= relaxAfter, prime > minPrime {
                prime -= 1
                smoothRun = 0
            }
            return false
        }
        playing = false
        pendingFade = true
        underruns += 1
        smoothRun = 0
        prime = min(maxPrime, prime + 1)
        return true
    }

    /// The player was stopped or rebuilt: nothing is queued any more. The learned `prime` is kept.
    public mutating func reset() {
        queued = 0
        playing = false
        pendingFade = true
        smoothRun = 0
    }
}
