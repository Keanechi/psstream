import Foundation
import Testing
@testable import RemotePlayKit

/// Vectors from private clean-room spec crypto.md 6.2 (S-011). Self-consistent, not console-verified.
@Suite("Stream crypt: keys, keystream, GMAC, ECDH")
struct StreamCryptTests {
    static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
    let secret = Array(UInt8(0x20)...0x3F)
    let handshake = Array(UInt8(0x50)...0x5F)
    let sample = Array(UInt8(0)...0x27)

    @Test(arguments: [
        (UInt8(2), "f78eab11fb70c3b97737026eb96d3717", "34268a101cdb4c97f4ab22afd5ec8c65", "385b2cf241f41f061972c6173cd35f6f", "cdac304adc9b435a13ac8efcfeecc1aa",
         "34990f9d4f98383efc8f2c7ae649251c2562e1a94a79c10215d304cb783e504f", "db3c6c3f", "14485c7e", "22b6d54e"),
        (UInt8(3), "8c3c38ec9997bcf913c022c82c55d620", "388d54c400e3b4e88ae5bc38602d9305", "8e7134d5b4005e7cb851f56c5ac78d23", "c3ee93fc998d78dd7ddd7c2a032ac9bd",
         "026f5ae34c1145ecc2e230e6639626d9e9e1b054e05c63c89cf3409cf81277e5", "7b67ccbf", "1ce20271", "dcbd3ab5"),
    ])
    func specVectors(_ v: (UInt8, String, String, String, String, String, String, String, String)) {
        let c = StreamCrypt.Cipher(sharedSecret: secret, handshakeKey: handshake, direction: v.0)
        #expect(Self.hex(c.baseKey) == v.1)
        #expect(Self.hex(c.baseIV) == v.2)
        #expect(Self.hex(c.macKey(0)) == v.3)
        #expect(Self.hex(c.macKey(1)) == v.4)
        #expect(Self.hex(c.keystream(at: 0, count: 32)) == v.5)
        #expect(Self.hex(c.mac(sample, at: 0)) == v.6)
        #expect(Self.hex(c.mac(sample, at: 32)) == v.7)
        #expect(Self.hex(c.mac(sample, at: 45_001)) == v.8)
    }

    @Test func keystreamAtOffsetMatchesSlice() {
        let c = StreamCrypt.Cipher(sharedSecret: secret, handshakeKey: handshake, direction: 2)
        let long = c.keystream(at: 0, count: 64)
        #expect(c.keystream(at: 5, count: 40) == Array(long[5..<45]))
        #expect(c.crypt(c.crypt(sample, at: 7), at: 7) == sample)
    }

    @Test func littleEndianAddCarries() {
        #expect(addLE([0xFF, 0xFF] + [UInt8](repeating: 0, count: 14), 1) == [0, 0, 1] + [UInt8](repeating: 0, count: 13))
        #expect(addLE([UInt8](repeating: 0xFF, count: 16), 1) == [UInt8](repeating: 0, count: 16))
    }

    @Test func ecdhAgreesBothWays() throws {
        let a = StreamCrypt.KeyExchange()
        let b = StreamCrypt.KeyExchange()
        #expect(a.publicKey.count == 65 && a.publicKey[0] == 0x04)
        #expect(a.signature.count == 32)
        let ab = try #require(a.sharedSecret(with: b.publicKey))
        #expect(ab.count == 32)
        #expect(ab == b.sharedSecret(with: a.publicKey))
        #expect(a.sharedSecret(with: [0x04] + [UInt8](repeating: 1, count: 64)) == nil) // not on the curve
    }

    @Test func ecdhKnownAnswer() throws {
        // secret = 1 → public key is the generator G (SEC 2); shared X with G is G.x.
        let one = [UInt8](repeating: 0, count: 31) + [1]
        let k = StreamCrypt.KeyExchange(secretKey: one)
        let gx = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        #expect(Self.hex(Array(k.publicKey[1..<33])) == gx)
        #expect(Self.hex(try #require(k.sharedSecret(with: k.publicKey))) == gx)
    }
}
