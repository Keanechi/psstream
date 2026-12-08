import Foundation
import Testing
@testable import RemotePlayKit

/// Inputs that used to trap (crash the app) on a hostile or corrupted stream. Each must now be
/// rejected or reported lost instead.
@Suite("Malformed input does not crash")
struct MalformedInputTests {
    @Test func protobufHugeLengthIsRejected() {
        // Field 1, wire type 2, length = UInt64.max: used to trap in Int(length).
        let data: [UInt8] = [0x0A] + Protobuf.varint(UInt64.max) + [1, 2, 3]
        #expect(Protobuf.decode(data) == nil)
        // Length Int.max: used to overflow i + length.
        #expect(Protobuf.decode([0x0A] + Protobuf.varint(UInt64(Int.max)) + [1]) == nil)
        // Length one past the end.
        #expect(Protobuf.decode([0x0A, 0x04, 1, 2, 3]) == nil)
        #expect(Protobuf.decode([0x0A, 0x03, 1, 2, 3])?.first?.value == .bytes([1, 2, 3]))
    }

    @Test func protobufHugeFieldNumberIsRejected() {
        #expect(Protobuf.decode(Protobuf.varint(UInt64.max & ~7) + [0]) == nil)
    }

    @Test func protobufRandomBytesNeverTrap() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let bytes = (0..<Int.random(in: 0...40, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            _ = Protobuf.decode(bytes)
        }
    }

    @Test func frameWithMoreThan256UnitsIsLostNotTrapped() {
        var assembler = FrameAssembler()
        var events: [FrameAssembler.Event] = []
        // 300 units with parity and missing sources: FEC can't run past 256 (Cauchy indices would trap).
        for j in [0, 299, 5] {
            events += assembler.add(VideoUnit(frameIndex: 1, unitIndex: j, totalUnits: 300, fecUnits: 40, data: [0, 0, 1, 2]))
        }
        // The next frame flushes it as lost and still works.
        events += assembler.add(VideoUnit(frameIndex: 2, unitIndex: 0, totalUnits: 1, fecUnits: 0, data: [0, 0, 9]))
        #expect(events == [.lost(from: 1, to: 1), .frame(index: 2, data: [9], usedFEC: false)])
    }

    /// media.md 3.1: up to 512 units per frame. All sources there means no FEC is needed.
    @Test func bigFrameWithAllSourcesBuilds() {
        var assembler = FrameAssembler()
        var events: [FrameAssembler.Event] = []
        for j in 0..<400 { events += assembler.add(VideoUnit(frameIndex: 1, unitIndex: j, totalUnits: 400, fecUnits: 0, data: [0, 0, 7])) }
        #expect(events == [.frame(index: 1, data: [UInt8](repeating: 7, count: 400), usedFEC: false)])
        // Over 512 is lost at once.
        #expect(assembler.add(VideoUnit(frameIndex: 2, unitIndex: 0, totalUnits: 513, fecUnits: 0, data: [0, 0, 1])) == [.lost(from: 2, to: 2)])
    }

    @Test func fecCountAtOrAboveTotalIsLost() {
        var assembler = FrameAssembler()
        // fec ≥ total gives k ≤ 0: (0..<k) used to trap.
        let events = assembler.add(VideoUnit(frameIndex: 1, unitIndex: 0, totalUnits: 3, fecUnits: 5, data: [0, 0, 1]))
        #expect(events == [.lost(from: 1, to: 1)])
    }

    @Test func tinyFECUnitDoesNotTrapRecovery() {
        var assembler = FrameAssembler()
        // k = 2, m = 1. Source 0 missing, parity unit 1 byte long: recovered units shorter than 2 bytes used to trap.
        var events = assembler.add(VideoUnit(frameIndex: 1, unitIndex: 2, totalUnits: 3, fecUnits: 1, data: [7]))
        events += assembler.add(VideoUnit(frameIndex: 1, unitIndex: 1, totalUnits: 3, fecUnits: 1, data: [0, 0, 5]))
        events += assembler.add(VideoUnit(frameIndex: 2, unitIndex: 0, totalUnits: 1, fecUnits: 0, data: [0, 0, 9]))
        #expect(events.contains(.lost(from: 1, to: 1)))
    }

    @Test func overlongSourceUnitIsTruncatedForRecovery() {
        let frame: [UInt8] = (0..<40).map { UInt8($0) }
        let (wire, _) = FrameAssemblerTests.units(frame, k: 4, m: 2, index: 1)
        var assembler = FrameAssembler()
        var events: [FrameAssembler.Event] = []
        // Lose source 0, make source 1 longer than U (garbage tail): used to index past the
        // shorter rows inside CauchyRS.decode.
        var long = wire[1]
        long.data += [UInt8](repeating: 0xEE, count: 50)
        for unit in [long, wire[2], wire[3], wire[4], wire[5]] { events += assembler.add(unit) }
        #expect(events.count == 1)
        if case .frame(_, _, let usedFEC) = events.first { #expect(usedFEC) }
    }

    @Test func randomUnitsNeverTrap() {
        var rng = SystemRandomNumberGenerator()
        var assembler = FrameAssembler()
        for n in 0..<3000 {
            let total = Int.random(in: 1...2048, using: &rng)
            let unit = VideoUnit(
                frameIndex: UInt16(n / 7),
                unitIndex: Int.random(in: 0..<total, using: &rng),
                totalUnits: total,
                fecUnits: Int.random(in: 0...1023, using: &rng),
                data: (0..<Int.random(in: 0...12, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            )
            _ = assembler.add(unit)
        }
    }

    @Test func randomCtrlBytesNeverTrap() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            var buffer = (0..<Int.random(in: 0...64, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            _ = SessionMessages.takeFrames(&buffer)
        }
    }
}
