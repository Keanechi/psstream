import Foundation
import Testing
@testable import RemotePlayKit

/// Mic audio to the console. S-019 (next-phase-answers.md 4).
@Suite("Microphone")
struct MicrophoneTests {
    private func frame(_ fill: UInt8) -> [UInt8] { [UInt8](repeating: fill, count: Microphone.frameBytes) }

    @Test func encoderMakesExactly40ByteFrames() throws {
        let encoder = try #require(OpusEncoder())
        let silence = [Float](repeating: 0, count: 480)
        let loud = (0..<480).map { _ in Float.random(in: -1...1) }
        #expect(encoder.encode(silence)?.count == 40)
        #expect(encoder.encode(loud)?.count == 40)
        #expect(encoder.encode([0, 0]) == nil)
    }

    @Test func packetOrderAndHeader() throws {
        var m = MicPacketizer()
        #expect(m.next([1, 2, 3]) == nil)
        let r1 = m.next(frame(1))
        let first = try #require(r1)
        #expect(first.header == [0x03, 0, 0, 0, 1, 0x00, 0x02, 0x28, 0x21, 5] + [UInt8](repeating: 0, count: 10))
        #expect(first.payload == frame(1) + frame(1) + frame(1))
        let r2 = m.next(frame(2))
        let second = try #require(r2)
        #expect(Array(second.header[1..<5]) == [0, 1, 0, 2])
        #expect(second.payload == frame(2) + frame(1) + frame(1))
        let r3 = m.next(frame(3))
        let third = try #require(r3)
        #expect(third.payload == frame(3) + frame(1) + frame(2))  // new, two ago, one ago
    }

    @Test func indexWraps() throws {
        var m = MicPacketizer()
        for _ in 0..<65_535 { _ = m.next(frame(0)) }
        let rLast = m.next(frame(0)), rWrapped = m.next(frame(0))
        let last = try #require(rLast), wrapped = try #require(rWrapped)
        #expect(Array(last.header[1..<5]) == [0xFF, 0xFF, 0, 0])
        #expect(Array(wrapped.header[1..<5]) == [0, 0, 0, 1])
    }

    @Test func sealedPacketDecryptsAndVerifies() throws {
        let cipher = StreamCrypt.Cipher(sharedSecret: [UInt8](repeating: 7, count: 32), handshakeKey: [UInt8](repeating: 9, count: 16), direction: 2)
        var m = MicPacketizer()
        let r = m.next(frame(0x42))
        let plain = try #require(r)
        let p: UInt64 = 0x1_0000_0020
        let packet = TakionSender.sealMic(plain, cipher: cipher, at: p)
        #expect(packet.count == 140)
        #expect(Array(packet[14..<18]) == [0, 0, 0, 0x20])
        #expect(cipher.crypt(Array(packet[20...]), at: p + 16) == plain.payload)
        var zeroed = packet
        zeroed.replaceSubrange(10..<14, with: [0, 0, 0, 0])
        #expect(cipher.mac(zeroed, at: p) == Array(packet[10..<14]))
    }

    @Test func muteToggleBytes() {
        #expect(Microphone.toggle(muted: true) == [0, 1, Microphone.mutedByte, 0x59])
        #expect(Microphone.toggle(muted: false)[2] != Microphone.mutedByte)
    }
}
