import Foundation
import CryptoKit
import CommonCrypto
import CSecp256k1

/// Stream crypto: secp256k1 ECDH, two AES keystreams with a little-endian counter, and a 4-byte GMAC.
/// Spec: private clean-room spec crypto.md 2-4 (S-011). Curve: SEC 2 secp256k1 via libsecp256k1 (S-014).
public enum StreamCrypt {
    /// Client key pair and the HMAC signature sent in BIG. S-011 crypto.md 2.1.
    public struct KeyExchange: Sendable {
        public let handshakeKey: [UInt8]
        /// 65-byte uncompressed SEC1 point.
        public let publicKey: [UInt8]
        public let signature: [UInt8]
        private let secretKey: [UInt8]

        public init(handshakeKey: [UInt8] = randomBytes(16), secretKey: [UInt8]? = nil) {
            var secret = secretKey ?? []
            if secret.isEmpty {
                repeat { secret = randomBytes(32) } while !Secp256k1.isValidSecret(secret)
            }
            self.handshakeKey = handshakeKey
            self.secretKey = secret
            publicKey = Secp256k1.publicKey(secret)
            signature = hmac(key: handshakeKey, publicKey)
        }

        /// 32-byte big-endian X of (our secret × their point). No KDF. S-011 crypto.md 2.2.
        public func sharedSecret(with remotePublicKey: [UInt8]) -> [UInt8]? {
            Secp256k1.sharedX(secret: secretKey, remotePublicKey: remotePublicKey)
        }
    }

    /// One direction's keystream and MAC. S-011 crypto.md 2.3-4.
    public struct Cipher: Sendable {
        public let baseKey: [UInt8]
        public let baseIV: [UInt8]
        let macKey0: [UInt8]

        /// d = 2 client→console ("local"), 3 console→client ("remote"). S-011 crypto.md 2.3.
        public init(sharedSecret: [UInt8], handshakeKey: [UInt8], direction: UInt8) {
            let out = hmac(key: sharedSecret, [0x01, direction, 0x00] + handshakeKey + [0x01, 0x00])
            baseKey = Array(out[0..<16])
            baseIV = Array(out[16..<32])
            macKey0 = fold(Array(SHA256.hash(data: baseKey + baseIV))) // baseIV + 0
        }

        /// MAC key j: from MAC key 0 and baseIV + j·44,910 (not 45,000). S-011 crypto.md 4.1.
        public func macKey(_ j: UInt64) -> [UInt8] {
            j == 0 ? macKey0 : fold(Array(SHA256.hash(data: macKey0 + addLE(baseIV, j * 44_910))))
        }

        /// MAC key changes every 45,000 bytes of key position. S-011 crypto.md 4.1.
        static func macKeyIndex(_ position: UInt64) -> UInt64 { position == 0 ? 0 : (position - 1) / 45_000 }

        /// Keystream bytes [position, position + count). Block k = AES-ECB(baseKey, baseIV + k). S-011 crypto.md 3.
        public func keystream(at position: UInt64, count: Int) -> [UInt8] {
            let first = position / 16
            let last = (position + UInt64(count) + 15) / 16
            var counters = [UInt8]()
            counters.reserveCapacity(Int(last - first) * 16)
            for k in first..<last { counters += addLE(baseIV, k) }
            let blocks = aesECB(key: baseKey, counters)   // one CommonCrypto call for all blocks
            let skip = Int(position % 16)
            return Array(blocks[skip..<skip + count])
        }

        /// Encrypt or decrypt (same operation).
        public func crypt(_ data: [UInt8], at position: UInt64) -> [UInt8] {
            zip(data, keystream(at: position, count: data.count)).map { $0 ^ $1 }
        }

        /// First 4 bytes of the AES-GCM tag over `packet` as AAD, empty plaintext, 16-byte IV = baseIV + ⌊p/16⌋.
        /// S-011 crypto.md 4.2. The caller zeroes the MAC (and for some types the key-position) field first.
        public func mac(_ packet: [UInt8], at position: UInt64) -> [UInt8] {
            let key = SymmetricKey(data: macKey(Self.macKeyIndex(position)))
            let iv = addLE(baseIV, position / 16)
            let tag = GMAC.tag(key: key, iv: iv, aad: packet)
            return Array(tag.prefix(4))
        }
    }

    public static func randomBytes(_ count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return bytes
    }
}

// MARK: Primitives

func hmac(key: [UInt8], _ message: [UInt8]) -> [UInt8] {
    Array(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
}

/// 32-byte digest folded to 16: bytes 0..15 XOR 16..31. S-011 crypto.md 4.1.
func fold(_ digest: [UInt8]) -> [UInt8] { (0..<16).map { digest[$0] ^ digest[$0 + 16] } }

/// 16-byte value as a little-endian 128-bit integer, plus n, mod 2^128. S-011 crypto.md 2.4.
func addLE(_ value: [UInt8], _ n: UInt64) -> [UInt8] {
    var out = value
    var carry = n
    var i = 0
    while carry != 0, i < 16 {
        let sum = UInt64(out[i]) + (carry & 0xFF)
        out[i] = UInt8(truncatingIfNeeded: sum)
        carry = (carry >> 8) + (sum >> 8)
        i += 1
    }
    return out
}

/// AES-128-ECB over whole blocks (CommonCrypto; CryptoKit has no ECB).
func aesECB(key: [UInt8], _ blocks: [UInt8]) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: blocks.count)
    var moved = 0
    CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
            key, key.count, nil, blocks, blocks.count, &out, out.count, &moved)
    return out
}

func aesBlock(key: [UInt8], _ block: [UInt8]) -> [UInt8] { aesECB(key: key, block) }

/// GMAC (GCM with empty plaintext) with a 16-byte IV, done by hand per NIST SP 800-38D so the
/// non-96-bit IV path is exact (S-011 crypto.md 4.2, 5; S-015).
enum GMAC {
    static func tag(key: SymmetricKey, iv: [UInt8], aad: [UInt8]) -> [UInt8] {
        let k = key.withUnsafeBytes { Array($0) }
        let h = aesBlock(key: k, [UInt8](repeating: 0, count: 16))
        // J0 = GHASH(IV ‖ pad ‖ [0]64 ‖ [len(IV) bits]64)
        let j0 = ghash(h, iv, lengthBlock: lengths(0, UInt64(iv.count) * 8))
        // S = GHASH(A ‖ pad ‖ [len(A)]64 ‖ [len(C)=0]64); tag = E(K, J0) XOR S
        let s = ghash(h, aad, lengthBlock: lengths(UInt64(aad.count) * 8, 0))
        return zip(aesBlock(key: k, j0), s).map { $0 ^ $1 }
    }

    private static func lengths(_ a: UInt64, _ b: UInt64) -> [UInt8] {
        withUnsafeBytes(of: a.bigEndian) { Array($0) } + withUnsafeBytes(of: b.bigEndian) { Array($0) }
    }

    private static func ghash(_ h: [UInt8], _ data: [UInt8], lengthBlock: [UInt8]) -> [UInt8] {
        let (hHi, hLo) = (load(h, 0), load(h, 8))
        var (yHi, yLo): (UInt64, UInt64) = (0, 0)
        var padded = data
        if padded.count % 16 != 0 { padded += [UInt8](repeating: 0, count: 16 - padded.count % 16) }
        padded += lengthBlock
        for start in stride(from: 0, to: padded.count, by: 16) {
            yHi ^= load(padded, start); yLo ^= load(padded, start + 8)
            (yHi, yLo) = multiply(yHi, yLo, hHi, hLo)
        }
        return withUnsafeBytes(of: yHi.bigEndian) { Array($0) } + withUnsafeBytes(of: yLo.bigEndian) { Array($0) }
    }

    private static func load(_ b: [UInt8], _ i: Int) -> UInt64 {
        var v: UInt64 = 0
        for k in 0..<8 { v = v << 8 | UInt64(b[i + k]) }
        return v
    }

    /// GF(2^128) multiply, bit-reflected as in SP 800-38D 6.3 (128-bit values as two big-endian halves).
    private static func multiply(_ xHi: UInt64, _ xLo: UInt64, _ yHi: UInt64, _ yLo: UInt64) -> (UInt64, UInt64) {
        var (zHi, zLo): (UInt64, UInt64) = (0, 0)
        var (vHi, vLo) = (yHi, yLo)
        for i in 0..<128 {
            let bit = i < 64 ? (xHi >> (63 - UInt64(i))) & 1 : (xLo >> (127 - UInt64(i))) & 1
            if bit != 0 { zHi ^= vHi; zLo ^= vLo }
            let lsb = vLo & 1
            vLo = vLo >> 1 | vHi << 63
            vHi >>= 1
            if lsb != 0 { vHi ^= 0xE100_0000_0000_0000 }
        }
        return (zHi, zLo)
    }
}

/// Thin wrapper over libsecp256k1 (S-014).
enum Secp256k1 {
    nonisolated(unsafe) private static let context = secp256k1_context_create(UInt32(SECP256K1_CONTEXT_NONE))!

    static func isValidSecret(_ secret: [UInt8]) -> Bool {
        secret.count == 32 && secp256k1_ec_seckey_verify(context, secret) == 1
    }

    static func publicKey(_ secret: [UInt8]) -> [UInt8] {
        var key = secp256k1_pubkey()
        precondition(secp256k1_ec_pubkey_create(context, &key, secret) == 1)
        var out = [UInt8](repeating: 0, count: 65)
        var length = 65
        secp256k1_ec_pubkey_serialize(context, &out, &length, &key, UInt32(SECP256K1_EC_UNCOMPRESSED))
        return out
    }

    /// Raw X coordinate of the shared point (custom hash function that just copies X).
    static func sharedX(secret: [UInt8], remotePublicKey: [UInt8]) -> [UInt8]? {
        var key = secp256k1_pubkey()
        guard secp256k1_ec_pubkey_parse(context, &key, remotePublicKey, remotePublicKey.count) == 1 else { return nil }
        var out = [UInt8](repeating: 0, count: 32)
        let copyX: secp256k1_ecdh_hash_function = { output, x32, _, _ in
            guard let output, let x32 else { return 0 }
            output.update(from: x32, count: 32)
            return 1
        }
        guard secp256k1_ecdh(context, &out, &key, secret, copyX, nil) == 1 else { return nil }
        return out
    }
}
