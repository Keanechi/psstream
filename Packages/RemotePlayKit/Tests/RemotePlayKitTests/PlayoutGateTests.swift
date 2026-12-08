import Testing
@testable import RemotePlayKit

@Suite("Audio playout gate: prime before playing, adapt after running dry")
struct PlayoutGateTests {
    @Test func holdsPlaybackUntilPrimed() {
        var gate = PlayoutGate(prime: 3, headroom: 5)
        #expect(gate.offer() == .schedule(startPlayback: false, fadeIn: true))
        #expect(gate.offer() == .schedule(startPlayback: false, fadeIn: false))
        #expect(gate.offer() == .schedule(startPlayback: true, fadeIn: false))
        #expect(gate.playing)
        #expect(gate.offer() == .schedule(startPlayback: false, fadeIn: false))
    }

    @Test func dropsPastTheLimitAndFadesTheNextOneIn() {
        var gate = PlayoutGate(prime: 1, maxPrime: 1, headroom: 1)
        _ = gate.offer()
        _ = gate.offer()
        #expect(gate.offer() == .drop)
        #expect(gate.queued == 2)
        _ = gate.finished()
        #expect(gate.offer() == .schedule(startPlayback: false, fadeIn: true))
    }

    @Test func runningDryPausesGrowsPrimeAndFadesBackIn() {
        var gate = PlayoutGate(prime: 2, maxPrime: 3, headroom: 5)
        _ = gate.offer()
        _ = gate.offer()
        #expect(gate.finished() == false)
        #expect(gate.finished() == true)
        #expect(gate.playing == false)
        #expect(gate.underruns == 1)
        #expect(gate.prime == 3)
        #expect(gate.offer() == .schedule(startPlayback: false, fadeIn: true))
        #expect(gate.offer() == .schedule(startPlayback: false, fadeIn: false))
        #expect(gate.offer() == .schedule(startPlayback: true, fadeIn: false))
    }

    @Test func primeStopsAtTheMaximum() {
        var gate = PlayoutGate(prime: 1, maxPrime: 2, headroom: 5)
        for _ in 0..<5 {
            while !gate.playing { _ = gate.offer() }
            while !gate.finished() {}
        }
        #expect(gate.prime == 2)
        #expect(gate.limit == 7)
    }

    @Test func queueStaysCappedAt80msWhenPrimeGrows() {
        var gate = PlayoutGate()
        for _ in 0..<10 {
            while !gate.playing { _ = gate.offer() }
            while !gate.finished() {}
        }
        #expect(gate.prime == 8)
        #expect(gate.limit == 8)
        #expect(PlayoutGate().limit == 8)
    }

    @Test func primeRelaxesAfterALongSmoothRun() {
        var gate = PlayoutGate(prime: 1, maxPrime: 4, headroom: 5, relaxAfter: 4)
        _ = gate.offer()
        #expect(gate.finished() == true)
        #expect(gate.prime == 2)
        _ = gate.offer()
        _ = gate.offer()
        // Keep one buffer queued while four others play through: a smooth run.
        for _ in 0..<4 {
            _ = gate.offer()
            #expect(gate.finished() == false)
        }
        #expect(gate.prime == 1)
    }

    @Test func finishedNeverGoesNegativeAndResetKeepsWhatWasLearned() {
        var gate = PlayoutGate()
        #expect(gate.finished() == false)
        #expect(gate.queued == 0)
        while !gate.playing { _ = gate.offer() }
        while !gate.finished() {}
        let learned = gate.prime
        _ = gate.offer()
        gate.reset()
        #expect(gate.queued == 0)
        #expect(gate.playing == false)
        #expect(gate.prime == learned)
        #expect(gate.offer() == .schedule(startPlayback: false, fadeIn: true))
    }
}
