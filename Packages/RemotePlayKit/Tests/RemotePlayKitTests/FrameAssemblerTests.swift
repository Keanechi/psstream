import Foundation
import Testing
@testable import RemotePlayKit

/// media.md 3 (S-011): units with a 2-byte padding count, Cauchy RS parity over full-size units.
@Suite("Video frame reassembly and FEC")
struct FrameAssemblerTests {
    /// Split `frame` into k source units of full size U (each starts with its padding count), plus m parity units.
    static func units(_ frame: [UInt8], k: Int, m: Int, index: UInt16) -> (wire: [VideoUnit], full: [[UInt8]]) {
        let per = (frame.count + k - 1) / k
        let size = per + 2
        var full: [[UInt8]] = []
        var wire: [VideoUnit] = []
        for j in 0..<k {
            let chunk = Array(frame[min(frame.count, j * per)..<min(frame.count, (j + 1) * per)])
            let pad = size - 2 - chunk.count
            let unit = [UInt8(pad >> 8), UInt8(pad & 0xFF)] + chunk
            full.append(unit + [UInt8](repeating: 0, count: pad))
            wire.append(VideoUnit(frameIndex: index, unitIndex: j, totalUnits: k + m, fecUnits: m, data: unit))
        }
        for i in 0..<m {
            wire.append(VideoUnit(frameIndex: index, unitIndex: k + i, totalUnits: k + m, fecUnits: m,
                                  data: CauchyRS.encode(sources: full, parity: i, m: m)))
        }
        return (wire, full)
    }

    let frame: [UInt8] = [0, 0, 0, 1, 0x65] + (0..<997).map { UInt8($0 % 251) }

    @Test func gfBasics() {
        #expect(CauchyRS.mul(2, 0x80) == 0x1D) // x · x^7 = x^8 ≡ 0x11D − 0x100
        for a in 1...255 { #expect(CauchyRS.mul(UInt8(a), CauchyRS.inv(UInt8(a))) == 1) }
    }

    @Test func unitInfoWord() {
        let u = VideoUnit(frameIndex: 1, unitInfo: 3 << 21 | 9 << 10 | 2, data: [])
        #expect(u.unitIndex == 3 && u.totalUnits == 10 && u.fecUnits == 2)
    }

    @Test func allSourcesNoFEC() {
        var a = FrameAssembler()
        let (wire, _) = Self.units(frame, k: 5, m: 2, index: 7)
        var out: [FrameAssembler.Event] = []
        for u in wire.prefix(5) { out += a.add(u) }
        #expect(out == [.frame(index: 7, data: frame, usedFEC: false)])
    }

    @Test(arguments: [[1], [0, 4], [2, 3]])
    func recoversMissingSourcesWithFEC(missing: [Int]) {
        var a = FrameAssembler()
        let (wire, _) = Self.units(frame, k: 5, m: 2, index: 9)
        var out: [FrameAssembler.Event] = []
        for u in wire where !missing.contains(u.unitIndex) { out += a.add(u) }
        #expect(out == [.frame(index: 9, data: frame, usedFEC: true)])
    }

    @Test func tooFewUnitsIsLostWhenNextFrameStarts() {
        var a = FrameAssembler()
        let (wire, _) = Self.units(frame, k: 5, m: 1, index: 3)
        var out: [FrameAssembler.Event] = []
        for u in wire where ![1, 2].contains(u.unitIndex) { out += a.add(u) }
        out += a.add(Self.units(frame, k: 5, m: 1, index: 4).wire[0])
        #expect(out == [.lost(from: 3, to: 3)])
    }

    @Test func gapInFrameIndexesIsReported() {
        var a = FrameAssembler()
        var out: [FrameAssembler.Event] = []
        for u in Self.units(frame, k: 2, m: 0, index: 10).wire { out += a.add(u) }
        for u in Self.units(frame, k: 2, m: 0, index: 13).wire { out += a.add(u) }
        #expect(out.contains(.lost(from: 11, to: 12)))
        #expect(out.filter { if case .frame = $0 { true } else { false } }.count == 2)
    }

    @Test func olderFrameIgnored() {
        var a = FrameAssembler()
        _ = a.add(Self.units(frame, k: 2, m: 0, index: 20).wire[0])
        #expect(a.add(Self.units(frame, k: 2, m: 0, index: 19).wire[0]).isEmpty)
    }
}

/// Unit-loss count behind the congestion report's "lost" field (transport.md 8, S-019 1.1).
@Suite("Congestion loss count")
struct UnitLossTests {
    let frame: [UInt8] = [0, 0, 0, 1, 0x65] + (0..<997).map { UInt8($0 % 251) }

    @Test func cleanFrameLosesNothing() {
        var a = FrameAssembler()
        for u in FrameAssemblerTests.units(frame, k: 4, m: 2, index: 1).wire { _ = a.add(u) }
        #expect(a.unitsLost == 0)
    }

    @Test func fecRecoveredFrameCountsMissingUnits() {
        var a = FrameAssembler()
        for u in FrameAssemblerTests.units(frame, k: 4, m: 2, index: 1).wire where u.unitIndex != 1 { _ = a.add(u) }
        #expect(a.unitsLost == 1)
    }

    @Test func lostAndSkippedFramesCountAllUnits() {
        var a = FrameAssembler()
        for u in FrameAssemblerTests.units(frame, k: 4, m: 2, index: 1).wire { _ = a.add(u) }
        // Frame 2: only one unit arrives. Frames 3-4 never arrive. Frame 5 starts.
        _ = a.add(FrameAssemblerTests.units(frame, k: 4, m: 2, index: 2).wire[0])
        _ = a.add(FrameAssemblerTests.units(frame, k: 4, m: 2, index: 5).wire[0])
        #expect(a.unitsLost == 5 + 2 * 6)
    }

    /// An incomplete frame then a gap: CORRUPTFRAME ranges overlap as the spec says (media.md 3.4),
    /// but each lost frame is counted once for the loss monitor.
    @Test func incompleteThenGapCountsEachFrameOnce() {
        var a = FrameAssembler()
        var events: [FrameAssembler.Event] = []
        for u in FrameAssemblerTests.units(frame, k: 4, m: 2, index: 1).wire { events += a.add(u) }
        events += a.add(FrameAssemblerTests.units(frame, k: 4, m: 2, index: 2).wire[0])
        events += a.add(FrameAssemblerTests.units(frame, k: 4, m: 2, index: 4).wire[0])
        #expect(events.filter { if case .lost = $0 { true } else { false } } == [.lost(from: 2, to: 2), .lost(from: 2, to: 3)])
        #expect(a.framesLost == 2)
    }

    @Test func dynamicBitrateSwitchControlsLossReporting() {
        var s = StreamSettings()
        #expect(s.launchSpec.reportLoss)
        s.dynamicBitrate = false
        #expect(!s.launchSpec.reportLoss)
    }
}
