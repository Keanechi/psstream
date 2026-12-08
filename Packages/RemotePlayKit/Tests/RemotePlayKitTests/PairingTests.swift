import Foundation
import Testing
@testable import RemotePlayKit

/// Test vectors from private clean-room spec pairing.md 7 and crypto.md 6.1 (S-011).
/// They are self-consistent, not yet checked against a console.
@Suite("Pairing: RP crypt, registration, wake credential")
struct PairingTests {
    static func hex(_ s: String) -> [UInt8] { Registration.bytes(hex: s.replacingOccurrences(of: " ", with: ""))! }
    static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
    static let ambassador = Array(UInt8(0)...15)
    static let pin: UInt32 = 12_345_678
    static let accountID: UInt64 = 0x0807_0605_0403_0201 // bytes 01..08 little-endian

    @Test func tablesHaveThirtyTwoRowsOfSixteen() {
        for table in [RPCrypt.tableA, RPCrypt.tableB, RPCrypt.tableREG, RPCrypt.tableAERO] {
            #expect(table.count == 32)
            #expect(table.allSatisfy { $0.count == 16 })
        }
    }

    @Test func registrationKeyAeropauseAndIV() {
        let crypt = RPCrypt.registration(pin: Self.pin, regKeyIndex: 1, ambassador: Self.ambassador)
        #expect(Self.hex(crypt.bright) == "d860e146bdb0bd94b460070bb1f3866d")
        #expect(Self.hex(RPCrypt.aeropause(ambassador: Self.ambassador, aeroKeyIndex: 8)) == "7b0a388cfad1da4345260d8aec78656c")
        #expect(Self.hex(crypt.iv(counter: 0)) == "8ad87b1f1a32e45d44ff2eaf1e6e3ccb")
    }

    @Test func registrationRequestBody() throws {
        let request = Registration.request(pin: Self.pin, accountID: Self.accountID, ambassador: Self.ambassador)
        let raw = request.data
        let split = try #require(raw.firstRange(of: Array("\r\n\r\n".utf8)))
        let head = String(decoding: raw[..<split.lowerBound], as: UTF8.self)
        let body = Array(raw[split.upperBound...])
        #expect(Registration.innerBlock(accountID: Self.accountID).count == 107)
        #expect(body.count == 0x1E0 + 107) // 587, same as capture S-008
        #expect(head.hasPrefix("POST /sie/ps5/rp/sess/rgst HTTP/1.1\r\n HTTP/1.1\r\nHOST: 10.0.2.15\r\n"))
        #expect(head.contains("Content-Length: 587"))
        #expect(Self.hex(Array(body[0x1E0..<0x1E0 + 32])) == "27b366fdb231f7ad85ea2f8967e9c26bfbf73bb401c250591bb4988cba551a56")
        let aero = RPCrypt.aeropause(ambassador: Self.ambassador, aeroKeyIndex: 8)
        #expect(Array(body[0x0C7..<0x0CF]) == Array(aero[8..<16]))
        #expect(Array(body[0x191..<0x199]) == Array(aero[0..<8]))
        #expect(body[0] == 0x41 && body[0x18D] == 0x41)
        let inner = request.crypt.decrypt(Array(body[0x1E0...]), counter: 0)
        #expect(String(decoding: inner, as: UTF8.self).contains("Np-AccountId: AQIDBAUGBwg=\r\n"))
    }

    @Test func sessionAuthVector() {
        let crypt = RPCrypt.session(nonce: Array(0xA0...0xAF), morning: Self.hex("00112233445566778899aabbccddeeff"))
        #expect(Self.hex(crypt.ambassador) == "12d1c29c42dbda7169d1fa8b9f9de485")
        #expect(Self.hex(crypt.bright) == "d43b86230c3aa06c4d0b25fc0ba9474b")
        let registKey = Array("12345678".utf8) + [UInt8](repeating: 0, count: 8)
        #expect(Data(crypt.encrypt(registKey, counter: 0)).base64EncodedString() == "mWc1uK4F4042zdMbXmbfgQ==")
    }

    @Test func parsesSuccessfulResponse() throws {
        let crypt = RPCrypt.registration(pin: Self.pin, regKeyIndex: 1, ambassador: Self.ambassador)
        let plain = "AP-Ssid: x\r\nPS5-Mac: 0a1b2c3d4e5f\r\nPS5-RegistKey: 3132616263646566\r\nRP-KeyType: 2\r\nPS5-Nickname: Example-PS5\r\nRP-Key: 00112233445566778899aabbccddeeff\r\n"
        let body = crypt.encrypt(Array(plain.utf8), counter: 0)
        let raw = Array("HTTP/1.1 200 OK\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body
        let result = try Registration.parseResponse(raw, crypt: crypt)
        #expect(result.registKey == Array("12abcdef".utf8) + [UInt8](repeating: 0, count: 8))
        #expect(result.registKeyHeader == "3132616263646566")
        #expect(Self.hex(result.rpKey) == "00112233445566778899aabbccddeeff")
        #expect(result.mac == "0a1b2c3d4e5f")
        #expect(result.nickname == "Example-PS5")
        #expect(result.wakeCredential == "313249263") // 0x12ABCDEF, pairing.md 5 example
    }

    @Test func failureCarriesConsoleReason() {
        let crypt = RPCrypt.registration(pin: 0, regKeyIndex: 1, ambassador: Self.ambassador)
        let raw = Array("HTTP/1.1 403 Forbidden\r\nRP-Application-Reason: 0x80108b09\r\nContent-Length: 0\r\n\r\n".utf8)
        #expect(throws: RegistrationError.console(reason: 0x8010_8B09)) { try Registration.parseResponse(raw, crypt: crypt) }
    }

    @Test func responseMissingRPKeyIsMalformed() {
        let crypt = RPCrypt.registration(pin: 0, regKeyIndex: 1, ambassador: Self.ambassador)
        let body = crypt.encrypt(Array("PS5-Mac: 0a1b2c3d4e5f\r\nPS5-RegistKey: 3132\r\n".utf8), counter: 0)
        let raw = Array("HTTP/1.1 200 OK\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body
        #expect(throws: RegistrationError.malformedResponse) { try Registration.parseResponse(raw, crypt: crypt) }
    }

    @Test func wakeCredentialIsSignedLikeTheCapture() {
        let high = RegistrationResult(registKey: Array("abcdef12".utf8) + [UInt8](repeating: 0, count: 8), rpKey: [], mac: "", nickname: nil)
        #expect(high.wakeCredential == String(Int32(bitPattern: 0xABCD_EF12))) // negative, as in S-010
        let tooLong = RegistrationResult(registKey: Array("123456789".utf8) + [UInt8](repeating: 0, count: 7), rpKey: [], mac: "", nickname: nil)
        #expect(tooLong.wakeCredential == nil)
    }

    @Test func probeBytes() {
        #expect(Registration.probe == [0x53, 0x52, 0x43, 0x33, 0x00])
        #expect(Registration.port == 9295)
    }
}
