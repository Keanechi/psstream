import Foundation
import Testing
@testable import RemotePlayKit

/// Per-packet receive cost: the work RemotePlaySession.receive does for one 1400-byte video packet
/// (GMAC verify, Takion header parse, decrypt, FrameAssembler add). Prints µs/packet; compare
/// `swift test` (Debug) with `swift test -c release -Xswiftc -enable-testing`.
@Suite("Receive cost benchmark")
struct ReceiveCostBenchmark {
    @Test func videoPacket() {
        let cipher = StreamCrypt.Cipher(sharedSecret: Array(0..<32), handshakeKey: Array(0..<16), direction: 3)
        let unitsPerFrame = 10
        var packet = [UInt8](repeating: 0xA5, count: 1400)
        packet[0] = 2
        var assembler = FrameAssembler()
        var position: UInt64 = 1
        var frames = 0
        let count = 1000
        let began = ContinuousClock.now
        for n in 0..<count {
            let frameIndex = UInt16(truncatingIfNeeded: n / unitsPerFrame)
            let unitInfo = UInt32(n % unitsPerFrame) << 21 | UInt32(unitsPerFrame - 1) << 10
            packet[3] = UInt8(frameIndex >> 8); packet[4] = UInt8(frameIndex & 0xFF)
            packet[5] = UInt8(unitInfo >> 24); packet[6] = UInt8(unitInfo >> 16 & 0xFF)
            packet[7] = UInt8(unitInfo >> 8 & 0xFF); packet[8] = UInt8(unitInfo & 0xFF)
            // Same steps as RemotePlaySession.verifyMAC + handleVideo.
            let offsets = Takion.fieldOffsets(2)!
            var zeroed = packet
            zeroed.replaceSubrange(offsets.mac..<offsets.mac + 4, with: [0, 0, 0, 0])
            let tag = cipher.mac(zeroed, at: position)
            #expect(tag.count == 4)
            var data = cipher.crypt(Array(packet[21...]), at: position + 16)
            data[0] = 0; data[1] = 0  // padding count, so the unit is well-formed after "decryption"
            for event in assembler.add(VideoUnit(frameIndex: readBE16(packet, 3), unitInfo: readBE32(packet, 5), data: data)) {
                if case .frame = event { frames += 1 }
            }
            position += 1400
        }
        let elapsed = ContinuousClock.now - began
        let us = Double(elapsed.components.seconds) * 1e6 + Double(elapsed.components.attoseconds) / 1e12
        print(String(format: "[bench] receive cost: %.1f µs/packet (%d packets, %d frames)", us / Double(count), count, frames))
        #expect(frames == count / unitsPerFrame)
    }
}
