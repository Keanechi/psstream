import Foundation
import CryptoKit
import CommonCrypto

/// "RP crypt": AES-128-CFB128 with an HMAC-SHA256-derived IV per message.
/// Spec: private clean-room spec crypto.md 1 (S-011). Names follow the spec.
public struct RPCrypt: Sendable, Equatable {
    /// AES-128 key.
    public let bright: [UInt8]
    /// Seed for every IV.
    public let ambassador: [UInt8]

    public init(bright: [UInt8], ambassador: [UInt8]) {
        precondition(bright.count == 16 && ambassador.count == 16)
        self.bright = bright
        self.ambassador = ambassador
    }

    /// PS5 HMAC key for IVs. S-011 crypto.md 1.3 / crypto-tables.md.
    static let hmacKey: [UInt8] = [0x46, 0x46, 0x87, 0xb3, 0x49, 0xca, 0x8c, 0xe8, 0x59, 0xc5, 0x27, 0x0f, 0x5d, 0x7a, 0x69, 0xd6]

    /// First 16 bytes of HMAC-SHA256(hmacKey, ambassador ‖ counter as 8-byte big-endian). S-011 crypto.md 1.2.
    public func iv(counter: UInt64) -> [UInt8] {
        var message = ambassador
        withUnsafeBytes(of: counter.bigEndian) { message.append(contentsOf: $0) }
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Self.hmacKey))
        return Array(Array(mac).prefix(16))
    }

    public func encrypt(_ data: [UInt8], counter: UInt64) -> [UInt8] { cfb(data, counter: counter, op: CCOperation(kCCEncrypt)) }
    public func decrypt(_ data: [UInt8], counter: UInt64) -> [UInt8] { cfb(data, counter: counter, op: CCOperation(kCCDecrypt)) }

    /// A fresh CFB128 stream per call (no carry-over). S-011 crypto.md 1.2.
    private func cfb(_ data: [UInt8], counter: UInt64, op: CCOperation) -> [UInt8] {
        let iv = iv(counter: counter)
        var ref: CCCryptorRef?
        guard CCCryptorCreateWithMode(op, CCMode(kCCModeCFB), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding),
                                      iv, bright, bright.count, nil, 0, 0, 0, &ref) == kCCSuccess, let ref else {
            preconditionFailure("CommonCrypto AES-CFB unavailable")
        }
        defer { CCCryptorRelease(ref) }
        var out = [UInt8](repeating: 0, count: data.count)
        var moved = 0
        CCCryptorUpdate(ref, data, data.count, &out, out.count, &moved)
        return out
    }

    // MARK: Key setup

    /// Registration (S-011 pairing.md 3.3, crypto.md 1.4a): REG row with bytes 12..15 XORed by the PIN (big-endian).
    public static func registration(pin: UInt32, regKeyIndex: Int, ambassador: [UInt8]) -> RPCrypt {
        var bright = tableREG[regKeyIndex]
        withUnsafeBytes(of: pin.bigEndian) { pinBytes in
            for i in 0..<4 { bright[12 + i] ^= pinBytes[i] }
        }
        return RPCrypt(bright: bright, ambassador: ambassador)
    }

    /// Session auth from the init nonce and the RP-Key ("morning"). S-011 crypto.md 1.4b.
    /// Constants 0x2D and 0x18: crypto-tables.md "Other PS5 constants".
    public static func session(nonce: [UInt8], morning: [UInt8]) -> RPCrypt {
        precondition(nonce.count == 16 && morning.count == 16)
        let a = tableA[Int(nonce[0] >> 3)]
        let b = tableB[Int(nonce[7] >> 3)]
        var ambassador = [UInt8](repeating: 0, count: 16)
        var bright = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 {
            ambassador[i] = (nonce[i] &- 0x2D &- UInt8(i)) ^ a[i]
            bright[i] = (morning[i] &+ 0x18 &+ UInt8(i)) ^ nonce[i] ^ b[i]
        }
        return RPCrypt(bright: bright, ambassador: ambassador)
    }

    /// How the registration ambassador travels to the console, obfuscated. S-011 pairing.md 3.3 (additive 0xD3).
    public static func aeropause(ambassador: [UInt8], aeroKeyIndex: Int) -> [UInt8] {
        let mask = tableAERO[aeroKeyIndex]
        return (0..<16).map { i in (ambassador[i] ^ mask[i]) &+ 0xD3 &+ UInt8(i) }
    }
}
