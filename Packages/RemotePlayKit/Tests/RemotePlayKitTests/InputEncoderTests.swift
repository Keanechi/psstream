import Foundation
import Testing
@testable import RemotePlayKit

/// input.md 2-3 (S-011).
@Suite("Input encoding")
struct InputEncoderTests {
    @Test func pressAndReleaseCross() {
        var e = InputEncoder()
        var s = ControllerState()
        s.buttons = [.faceBottom]
        #expect(e.events(for: s) == [.init(sequence: 0, bytes: [0x80, 0x88, 0xFF])])
        s.buttons = []
        #expect(e.events(for: s) == [.init(sequence: 1, bytes: [0x80, 0x88, 0x00])])
        let h = e.historyPayload!
        #expect(h.sequence == 1 && h.countMinusOne == 1)
        #expect(h.bytes == [0x80, 0x88, 0x00, 0x80, 0x88, 0xFF]) // newest first
    }

    @Test func orderIsReleasesThenPressesThenTriggers() {
        var e = InputEncoder()
        var s = ControllerState()
        s.buttons = [.l1, .options]
        _ = e.events(for: s)
        s.buttons = [.faceTop, .r3]
        s.r2 = 1
        let bytes = e.events(for: s).map(\.bytes)
        #expect(bytes == [[0x80, 0x84, 0x00], [0x80, 0x8C], [0x80, 0x8B, 0xFF], [0x80, 0xB0], [0x80, 0x87, 0xFF]])
    }

    @Test func keepsEightMostRecent() {
        var e = InputEncoder()
        var s = ControllerState()
        for i in 0..<10 { s.buttons = i % 2 == 0 ? [.faceLeft] : []; _ = e.events(for: s) }
        #expect(e.recent.count == 8)
        #expect(e.historyPayload?.sequence == 9)
        #expect(e.historyPayload?.countMinusOne == 7)
    }

    @Test func sticksBigEndianUpIsNegative() {
        var s = ControllerState()
        s.leftStick = [1, 1] // clamped to unit circle
        s.rightStick = [0, -1]
        let p = InputEncoder.statePayload(s)
        #expect(p.count == 28)
        let lx = Int16(bitPattern: readBE16(p, 17)), ly = Int16(bitPattern: readBE16(p, 19))
        #expect(lx > 23_000 && lx < 23_200 && ly < -23_000)  // ≈ ±0.707
        #expect(Int16(bitPattern: readBE16(p, 23)) == 32767) // right stick down → +Y
        #expect(Array(p[25...]) == [0, 0, 1])
    }
}

/// Button spam: 20 press/release pairs within 200 ms must reach the sink as 40 ordered edges,
/// and the encoder must turn them into 40 ordered history events. (Keane: "I can't button spam".)
@Suite("Input ordering under button spam")
struct InputSpamTests {
    actor Recorder: InputSink {
        var states: [ControllerState] = []
        func send(_ state: ControllerState) async {
            try? await Task.sleep(for: .microseconds(Int.random(in: 0...300))) // a slow, jittery sink
            states.append(state)
        }
    }

    @Test func fortyEdgesArriveInOrder() async throws {
        let recorder = Recorder()
        let queue = OrderedInputQueue(sink: recorder)
        var expected: [ControllerState] = []
        for _ in 0..<20 {
            var down = ControllerState(); down.buttons = [.faceBottom]
            queue.push(down); expected.append(down)
            try await Task.sleep(for: .milliseconds(2))
            let up = ControllerState()
            queue.push(up); expected.append(up)
            try await Task.sleep(for: .milliseconds(2))
        }
        try await Task.sleep(for: .milliseconds(300))
        let got = await recorder.states
        #expect(got == expected)

        var encoder = InputEncoder()
        let events = got.flatMap { encoder.events(for: $0) }
        #expect(events.count == 40)
        #expect(events.map(\.sequence) == (0..<40).map(UInt16.init))
        #expect(events.enumerated().allSatisfy { i, e in e.bytes == [0x80, 0x88, i % 2 == 0 ? 0xFF : 0x00] })
    }
}

@Suite("Controller feedback (input.md 5)")
struct FeedbackTests {
    @Test func rumble() {
        #expect(ControllerFeedback.parse(dataType: 7, [0, 200, 40]) == .rumble(left: 200, right: 40))
        #expect(ControllerFeedback.parse(dataType: 7, [0, 1]) == nil)
    }

    @Test func padInfoBothForms() {
        var short = [UInt8](repeating: 0, count: 17)
        short[0] = 1; short[1] = 10; short[2] = 20; short[3] = 30
        #expect(ControllerFeedback.parse(dataType: 9, short) == .padInfo(red: 10, green: 20, blue: 30, playerIndex: 1))
        var long = [UInt8](repeating: 0, count: 25)
        long[8] = 2; long[9] = 255; long[10] = 0; long[11] = 128
        #expect(ControllerFeedback.parse(dataType: 9, long) == .padInfo(red: 255, green: 0, blue: 128, playerIndex: 2))
    }

    /// S-019 3: byte 1/2 types, 5..14 left and 15..24 right parameters; 0x05 clears.
    @Test func triggerEffects() {
        var d = [UInt8](repeating: 0, count: 25)
        d[1] = 0x21; d[2] = 0x05
        for i in 5..<15 { d[i] = UInt8(i) }
        let parsed = ControllerFeedback.parse(dataType: 11, d)
        #expect(parsed == .triggers(left: TriggerEffect(type: 0x21, parameters: Array(5..<15)), right: .off))
        #expect(TriggerEffect.off.mode == .off)
        #expect(TriggerEffect(type: 0x21, parameters: []).mode == .unmapped(0x21))
        #expect(ControllerFeedback.parse(dataType: 11, [UInt8](repeating: 0, count: 24)) == nil)
    }

    private func effect(_ type: UInt8, _ p: [UInt8]) -> TriggerEffect.Mode {
        TriggerEffect(type: type, parameters: p + [UInt8](repeating: 0, count: 10 - p.count)).mode
    }

    /// S-020 T-AT1 0x21: mask 0x0221 = positions 0, 5, 9; packed 0x0001003F = position 0 → 7 (strength 8),
    /// position 1 → 7 (masked out), position 5 → 2 (strength 3), position 9 → 0 (strength 1).
    @Test func triggerFeedbackZones() {
        #expect(effect(0x21, [0x21, 0x02, 0x3F, 0x00, 0x01, 0x00]) == .feedback(strengths: [1, 0, 0, 0, 0, 3 / 8, 0, 0, 0, 1 / 8]))
        #expect(effect(0x21, []) == .feedback(strengths: [Float](repeating: 0, count: 10)))
    }

    /// S-020 T-AT1 0x25: mask bits 2 and 7, P2 = 5 → strength 6/8.
    @Test func triggerWeapon() {
        #expect(effect(0x25, [0x84, 0x00, 0x05]) == .weapon(start: 2 / 9, end: 7 / 9, strength: 0.75))
        #expect(effect(0x25, [0x8C, 0x00, 0x05]) == .unmapped(0x25))  // three bits set
        #expect(effect(0x25, [0x03, 0x00, 0x05]) == .unmapped(0x25))  // start 0 is out of range
        #expect(effect(0x25, [0x04, 0x02, 0x05]) == .unmapped(0x25))  // end 9 is out of range
    }

    /// S-020 T-AT1 0x26: all 10 positions at amplitude 4/8 (packed 0x1B6DB6DB), 255 Hz at P8.
    @Test func triggerVibration() {
        #expect(effect(0x26, [0xFF, 0x03, 0xDB, 0xB6, 0x6D, 0x1B, 0, 0, 0xFF]) == .vibration(amplitudes: [Float](repeating: 0.5, count: 10), frequency: 1))
    }

    /// S-020: older 0x01 best effort, start P0/255 and force P1/255; other types stay off.
    @Test func triggerSimpleAndUnknown() {
        #expect(effect(0x01, [128, 255]) == .feedback(strengths: [0, 0, 0, 0, 0, 1, 1, 1, 1, 1]))
        #expect(effect(0x02, [10, 200]) == .unmapped(0x02))
        #expect(effect(0xFC, []) == .unmapped(0xFC))
    }
}
