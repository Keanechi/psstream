import Foundation

/// PIN registration with a PS5. Spec: private clean-room spec pairing.md 2-4 (S-011).
public enum Registration {
    /// UDP probe and TCP registration port. S-011 pairing.md 2-3.
    public static let port: UInt16 = 9295
    /// `SRC3` + NUL; the reply starts with `RES3`. S-011 pairing.md 2 (also seen in capture S-008).
    public static let probe: [UInt8] = Array("SRC3".utf8) + [0]
    public static let probeReplyPrefix: [UInt8] = Array("RES3".utf8)

    /// Fixed `Client-Type` for PS5. S-011 pairing.md 3.4.
    static let clientType = "dabfa2ec873de5839bee8d3f4c0239c4282c07c25c6077a2931afcf0adc0d34f"
    static let fillerLength = 0x1E0
    static let filler: UInt8 = 0x41

    /// The bytes to send, and the cipher state needed to read the reply.
    public struct Request: Sendable {
        public let data: [UInt8]
        public let crypt: RPCrypt
    }

    /// Builds the full HTTP request (headers + body). S-011 pairing.md 3.
    public static func request(pin: UInt32, accountID: UInt64, ambassador: [UInt8]) -> Request {
        var body = [UInt8](repeating: filler, count: fillerLength)
        // Key selectors are read from the filler before the aeropause is written. S-011 pairing.md 3.2.
        let regKeyIndex = Int(body[0x18D] & 0x1F)
        let aeroKeyIndex = Int(body[0x000] >> 3)
        let crypt = RPCrypt.registration(pin: pin, regKeyIndex: regKeyIndex, ambassador: ambassador)
        let aeropause = RPCrypt.aeropause(ambassador: ambassador, aeroKeyIndex: aeroKeyIndex)
        body.replaceSubrange(0x0C7..<0x0CF, with: aeropause[8..<16])
        body.replaceSubrange(0x191..<0x199, with: aeropause[0..<8])
        body += crypt.encrypt(innerBlock(accountID: accountID), counter: 0)

        // Header lines as the reference client sends them, stray " HTTP/1.1" and placeholder HOST included. S-011 pairing.md 3.1.
        let header = [
            "POST /sie/ps5/rp/sess/rgst HTTP/1.1",
            " HTTP/1.1",
            "HOST: 10.0.2.15",
            "User-Agent: remoteplay Windows",
            "Connection: close",
            "Content-Length: \(body.count)",
            "RP-Version: 1.0",
            "",
            "",
        ].joined(separator: "\r\n")
        return Request(data: Array(header.utf8) + body, crypt: crypt)
    }

    /// Plaintext inner header block. Account ID as 8 bytes little-endian, base64. S-011 pairing.md 1, 3.4.
    static func innerBlock(accountID: UInt64) -> [UInt8] {
        let id = withUnsafeBytes(of: accountID.littleEndian) { Data($0) }.base64EncodedString()
        return Array("Client-Type: \(clientType)\r\nNp-AccountId: \(id)\r\n".utf8)
    }

    /// Parses a full HTTP response (header block + body). S-011 pairing.md 4.
    public static func parseResponse(_ raw: [UInt8], crypt: RPCrypt) throws(RegistrationError) -> RegistrationResult {
        guard let split = raw.firstRange(of: Array("\r\n\r\n".utf8)) else { throw .malformedResponse }
        let head = String(decoding: raw[..<split.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let status = lines.removeFirst().split(separator: " ")
        let headers = fields(lines)
        guard status.count >= 2, status[1] == "200" else {
            let reason = headers["RP-Application-Reason"].flatMap { UInt32($0.replacingOccurrences(of: "0x", with: ""), radix: 16) }
            throw .console(reason: reason)
        }
        var body = Array(raw[split.upperBound...])
        if let length = headers["Content-Length"].flatMap(Int.init), length <= body.count { body = Array(body.prefix(length)) }
        let plain = String(decoding: crypt.decrypt(body, counter: 0), as: UTF8.self)
        let values = fields(plain.components(separatedBy: "\r\n"))
        guard let registHex = values["PS5-RegistKey"], let regist = bytes(hex: registHex), (1...16).contains(regist.count),
              let rpKeyHex = values["RP-Key"], let rpKey = bytes(hex: rpKeyHex), rpKey.count == 16,
              let mac = values["PS5-Mac"], !mac.isEmpty
        else { throw .malformedResponse }
        return RegistrationResult(
            registKey: regist + [UInt8](repeating: 0, count: 16 - regist.count),
            rpKey: rpKey,
            mac: mac,
            nickname: values["PS5-Nickname"]
        )
    }

    static func fields(_ lines: [String]) -> [String: String] {
        var out: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            out[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    static func bytes(hex: String) -> [UInt8]? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(decoding: chars[i..<i + 2], as: UTF8.self), radix: 16) else { return nil }
            out.append(byte)
        }
        return out
    }
}

public enum RegistrationError: Error, Equatable, Sendable {
    /// The console didn't answer the `SRC3` probe.
    case noResponder
    /// Non-200 reply with the console's `RP-Application-Reason`. S-011 pairing.md 4.
    case console(reason: UInt32?)
    case malformedResponse
    case network(String)

    /// Short, user-facing. Codes from S-011 pairing.md 4.
    public var message: String {
        switch self {
        case .noResponder: "The console didn't answer. Check it's on and Remote Play is enabled."
        case .console(0x8010_8B09): "That code didn't work. Codes expire after a few minutes, so get a fresh one."
        case .console(0x8010_8B02): "The console didn't accept the PSN account ID. Check it in Settings."
        case .console(0x8010_8B10): "Remote Play is already in use on the console."
        case .console(0x8010_8B15): "Remote Play on the console stopped. Restart it and try again."
        case .console(0x8010_8B11): "The console uses a different Remote Play version."
        case .console(let code): "Pairing failed (\(code.map { "0x" + String($0, radix: 16) } ?? "no code"))."
        case .malformedResponse: "The console sent a reply we couldn't read."
        case .network(let detail): "Couldn't reach the console (\(detail))."
        }
    }
}

/// What to keep after pairing. RP-Key and the regist key are secrets (Keychain). S-011 pairing.md 4, 6.
public struct RegistrationResult: Sendable, Equatable, Codable {
    /// Decoded `PS5-RegistKey`, zero-padded to 16 bytes. S-011 pairing.md 4.1.
    public var registKey: [UInt8]
    /// 16-byte long-term session secret ("morning").
    public var rpKey: [UInt8]
    /// Console MAC, 12 hex characters.
    public var mac: String
    public var nickname: String?

    public init(registKey: [UInt8], rpKey: [UInt8], mac: String, nickname: String?) {
        self.registKey = registKey
        self.rpKey = rpKey
        self.mac = mac
        self.nickname = nickname
    }

    /// The ASCII characters of the regist key, up to the first zero byte.
    var registKeyText: String { String(decoding: registKey.prefix { $0 != 0 }, as: UTF8.self) }

    /// `RP-Registkey` for session init: hex of the buffer up to the first zero. S-011 pairing.md 4.1.
    public var registKeyHeader: String { registKey.prefix { $0 != 0 }.map { String(format: "%02x", $0) }.joined() }

    /// WAKEUP `user-credential`: the regist key characters read as hex. S-011 pairing.md 5 says print it in decimal;
    /// the official app's capture (S-010) shows a negative value, so we print it as a signed 32-bit number.
    /// TODO(spec): D6b in OPEN_QUESTIONS.
    public var wakeCredential: String? {
        let text = registKeyText
        guard (1...8).contains(text.count), let value = UInt32(text, radix: 16) else { return nil }
        return String(Int32(bitPattern: value))
    }
}
