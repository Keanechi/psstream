import Testing
@testable import RemotePlayKit

@Suite("Stats overlay thresholds and formatting (UX_SPEC 3.6)")
struct StatsTests {
    private func stats(rtt: Double = 6, decode: Double = 3, recentDrops: Int = 0) -> StreamStats {
        StreamStats(rttMs: rtt, decodeMs: decode, droppedFrames: 0, recentDrops: recentDrops, bitrateMbps: 20)
    }

    @Test func healthyIsGood() {
        #expect(stats().quality == .good)
    }

    @Test(arguments: [(40.0, StatLevel.normal), (40.1, .warning), (80, .warning), (80.1, .critical)])
    func rttThresholds(_ rtt: Double, _ level: StatLevel) {
        #expect(stats(rtt: rtt).rttLevel == level)
    }

    @Test(arguments: [(8.0, StatLevel.normal), (8.5, .warning), (16.5, .critical)])
    func decodeThresholds(_ decode: Double, _ level: StatLevel) {
        #expect(stats(decode: decode).decodeLevel == level)
    }

    @Test(arguments: [(0, StatLevel.normal), (1, .warning), (5, .warning), (6, .critical)])
    func dropThresholds(_ drops: Int, _ level: StatLevel) {
        #expect(stats(recentDrops: drops).dropsLevel == level)
    }

    @Test func worstStatDecidesQuality() {
        #expect(stats(rtt: 50).quality == .okay)
        #expect(stats(rtt: 50, decode: 20).quality == .poor)
    }

    @Test func formatting() {
        #expect(StatsFormatter.rtt(6.4) == "6 ms")
        #expect(StatsFormatter.decode(3.14) == "3.1 ms")
        #expect(StatsFormatter.dropped(0) == "0")
        #expect(StatsFormatter.bitrate(24.8) == "24.8 Mb/s")
    }

    @Test func simulatedStatsAreStable() {
        #expect(SimulatedStats.at(seconds: 1) == SimulatedStats.at(seconds: 1))
        #expect(SimulatedStats.at(seconds: 0).quality == .good)
    }
}

@Suite("Latency breakdown")
struct LatencyBreakdownTests {
    @Test func percentilesPerStageAndRefresh() {
        var b = LatencyBreakdown()
        for ms in 1...100 { b.record(.decode, ms: Double(ms)) }
        b.record(.input, ms: 3)
        b.record(.input, ms: .nan)  // ignored
        for _ in 0..<10 { b.recordTick(intervalMs: 1000.0 / 120) }
        let s = b.drain()
        #expect(s[.decode] == .init(p50: 50, p95: 95, count: 100))
        #expect(s[.input] == .init(p50: 3, p95: 3, count: 1))
        #expect(s[.present].count == 0)
        #expect(abs(s.refreshHz - 120) < 0.01)
        #expect(b.drain()[.decode].count == 0)  // new window
    }
}
