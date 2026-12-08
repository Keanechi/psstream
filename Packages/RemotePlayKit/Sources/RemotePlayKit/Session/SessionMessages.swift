import Foundation

/// Session init and ctrl over TCP 9295. Spec: private clean-room spec session.md 2-4 (S-011).
public enum SessionMessages {
    /// `GET /sie/ps5/rp/sess/init`. session.md 2.
    static func initRequest(host: String, registKeyHeader: String) -> [UInt8] {
        http([
            "GET /sie/ps5/rp/sess/init HTTP/1.1",
            "Host: \(host):\(Registration.port)",
            "User-Agent: remoteplay Windows",
            "Connection: close",
            "Content-Length: 0",
            "RP-Registkey: \(registKeyHeader)",
            "Rp-Version: 1.0",
        ])
    }

    /// 16-byte nonce from a 200 reply. session.md 2.1.
    static func parseInit(_ raw: [UInt8]) throws(RegistrationError) -> [UInt8] {
        let (status, headers, _) = try splitResponse(raw)
        guard status == 200 else { throw .console(reason: reason(headers)) }
        guard let nonce = headers["rp-nonce"].flatMap({ Data(base64Encoded: $0) }), nonce.count == 16 else { throw .malformedResponse }
        return Array(nonce)
    }

    /// Fixed 10 bytes, 16 random, 6 zero. session.md 3.2.
    static func deviceID(random: [UInt8] = StreamCrypt.randomBytes(16)) -> [UInt8] {
        [0x00, 0x18, 0x00, 0x00, 0x00, 0x07, 0x00, 0x40, 0x00, 0x80] + random + [0, 0, 0, 0, 0, 0]
    }

    public enum Codec: UInt32, Sendable { case h264 = 1, hevc = 2, hevcHDR = 3 }

    /// `GET /sie/ps5/rp/sess/ctrl` with RP-Auth, RP-Did, RP-OSType, RP-StartBitrate, RP-StreamingType at local counters 0-4. session.md 3.1.
    static func ctrlRequest(host: String, crypt: RPCrypt, registKey: [UInt8], deviceID: [UInt8], codec: Codec) -> [UInt8] {
        let enc = { (data: [UInt8], counter: UInt64) in Data(crypt.encrypt(data, counter: counter)).base64EncodedString() }
        return http([
            "GET /sie/ps5/rp/sess/ctrl HTTP/1.1",
            "Host: \(host):\(Registration.port)",
            "User-Agent: remoteplay Windows",
            "Connection: keep-alive",
            "Content-Length: 0",
            "RP-Auth: \(enc(registKey, 0))",
            "RP-Version: 1.0",
            "RP-Did: \(enc(deviceID, 1))",
            "RP-ControllerType: 3",
            "RP-ClientType: 11",
            "RP-OSType: \(enc(Array("Win10.0.0".utf8) + [0], 2))",
            "RP-ConPath: 1",
            "RP-PadProcNo: 3",
            "RP-StartBitrate: \(enc([0, 0, 0, 0], 3))",
            "RP-StreamingType: \(enc(le(codec.rawValue), 4))",
        ])
    }

    struct CtrlResponse {
        /// 0 PS4, 1 PS4 Pro, 2 PS5 (if the console sent RP-Server-Type).
        var serverType: UInt8?
        var prohibited: Bool
        /// Bytes after the header block: the start of the framed channel.
        var rest: [UInt8]
    }

    /// session.md 3.3. Consumes remote counter 0 only if RP-Server-Type decodes to 16 bytes.
    static func parseCtrl(_ raw: [UInt8], crypt: RPCrypt) throws(RegistrationError) -> CtrlResponse {
        let (status, headers, rest) = try splitResponse(raw)
        guard status == 200 else { throw .console(reason: reason(headers)) }
        var serverType: UInt8?
        if let encoded = headers["rp-server-type"].flatMap({ Data(base64Encoded: $0) }), encoded.count == 16 {
            serverType = crypt.decrypt(Array(encoded), counter: 0).first
        }
        return CtrlResponse(serverType: serverType, prohibited: headers["rp-prohibit"] == "1", rest: rest)
    }

    // MARK: Framed control channel (session.md 4)

    public enum MessageType: UInt16 {
        case sessionID = 0x0033, heartbeatRequest = 0x00FE, heartbeatReply = 0x01FE
        case loginPINRequest = 0x0004, loginPINReply = 0x8004, loginResult = 0x0005
        case standby = 0x0050, micToggle = 0x0036, displayDevices = 0x0910
        case dualSenseFeatures = 0x0013, dualSenseUnknown = 0x0011
        /// S-019 4.1: connect the microphone, once per session, payload `00 00`.
        case micConnect = 0x0030
        /// S-019 5: on-screen keyboard. Enable (C), opened (S), closed by the console (S), set text (C), close (C).
        case keyboardEnable = 0x000D, keyboardEnableToggle = 0x0020, keyboardOpened = 0x0021
        case keyboardClosed = 0x0022, keyboardSetText = 0x0023, keyboardChanged = 0x0024, keyboardClose = 0x0025
    }

    /// Text entry on the client instead of the console's own keyboard. S-019 5, session.md 4.3.
    public enum Keyboard {
        /// 0x000D payload (meaning unknown, sent as given). S-019 5.1.
        static let enable: [UInt8] = [0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x05, 0xae] + [UInt8](repeating: 0, count: 8)
        /// 0x0020 payload. S-019 5.1.
        static let enableToggle: [UInt8] = [0x01]
        /// The longest text we send: keeps 0x0023 under the ctrl frame cap.
        static let maxTextBytes = SessionMessages.maxCtrlPayload - 36

        /// 0x0021: 28 unknown bytes (ignored; maybe kind, max length, flags: S-020 K1), BE32 length, UTF-8 text. Nil if short or the length runs past the payload.
        static func openedText(_ payload: [UInt8]) -> String? {
            guard payload.count >= 32 else { return nil }
            let length = Int(readBE32(payload, 28))
            guard length <= payload.count - 32 else { return nil }
            return String(decoding: payload[32..<32 + length], as: UTF8.self)
        }

        /// 0x0024: 40-byte header with the text length again at 36, then the text. session.md 4.3.
        static func changedText(_ payload: [UInt8]) -> String? {
            guard payload.count >= 40 else { return nil }
            let length = Int(readBE32(payload, 36))
            guard length <= payload.count - 40 else { return nil }
            return String(decoding: payload[40..<40 + length], as: UTF8.self)
        }

        /// 0x0023: counter, length, 24 zero bytes, length again, then the whole text. S-019 5.3. Zeros in the
        /// unknown fields are what the console accepts (S-020 K1).
        static func setText(counter: UInt32, _ text: String) -> [UInt8] {
            let bytes = Array(text.utf8)
            let length = be(UInt32(bytes.count))
            return be(counter) + length + [UInt8](repeating: 0, count: 24) + length + bytes
        }

        /// 0x0025: `00 00 00 00` accept, `00 00 00 01` cancel. S-019 5.2.
        static func close(accept: Bool) -> [UInt8] { [0, 0, 0, accept ? 0 : 1] }
    }

    /// Length (BE32), type (BE16), 0x0000, payload (already encrypted by the caller).
    static func frame(type: UInt16, payload: [UInt8]) -> [UInt8] {
        be(UInt32(payload.count)) + be(type) + [0, 0] + payload
    }

    /// Ctrl messages are a few bytes to a few hundred (session.md 4). Anything past this is a broken
    /// or hostile stream, not something to buffer up to 4 GiB for.
    static let maxCtrlPayload = 64 * 1024

    /// Splits complete frames off the front of `buffer`. Nil (and `buffer` emptied) if a frame
    /// claims a length over `maxCtrlPayload`: the channel can't be resynchronised after that.
    static func takeFrames(_ buffer: inout [UInt8]) -> [(type: UInt16, payload: [UInt8])]? {
        var out: [(UInt16, [UInt8])] = []
        while buffer.count >= 8 {
            let length = Int(readBE32(buffer, 0))
            guard length <= maxCtrlPayload else {
                buffer.removeAll()
                return nil
            }
            guard buffer.count >= 8 + length else { break }
            out.append((readBE16(buffer, 4), Array(buffer[8..<8 + length])))
            buffer.removeFirst(8 + length)
        }
        return out
    }

    /// Byte 0 is normally 0x4A; the rest is the ID, ASCII letters and digits, 24...78 long. session.md 4.2.
    static func sessionID(fromDecrypted payload: [UInt8]) -> String? {
        guard payload.count > 1 else { return nil }
        let id = String(decoding: payload.dropFirst(), as: UTF8.self)
        guard (24..<79).contains(id.count), id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return id
    }

    /// Reference client's fallback: monotonic seconds in decimal, then base64 of 48 random bytes. session.md 4.2.
    static func fallbackSessionID(uptime: TimeInterval = ProcessInfo.processInfo.systemUptime,
                                  random: [UInt8] = StreamCrypt.randomBytes(48)) -> String {
        "\(Int(uptime))" + Data(random).base64EncodedString()
    }

    // MARK: Helpers

    static func http(_ lines: [String]) -> [UInt8] { Array((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) }

    /// (status, lower-cased headers, bytes after the header block).
    static func splitResponse(_ raw: [UInt8]) throws(RegistrationError) -> (Int, [String: String], [UInt8]) {
        guard let split = raw.firstRange(of: Array("\r\n\r\n".utf8)) else { throw .malformedResponse }
        var lines = String(decoding: raw[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let status = lines.removeFirst().split(separator: " ")
        guard status.count >= 2, let code = Int(status[1]) else { throw .malformedResponse }
        var headers: [String: String] = [:]
        for (k, v) in Registration.fields(lines) { headers[k.lowercased()] = v }
        return (code, headers, Array(raw[split.upperBound...]))
    }

    static func reason(_ headers: [String: String]) -> UInt32? {
        headers["rp-application-reason"].flatMap { UInt32($0.replacingOccurrences(of: "0x", with: ""), radix: 16) }
    }
}

/// The JSON the console reads from BIG. transport.md 6.4. Most values are the spec's placeholders.
public struct LaunchSpec: Sendable {
    public var width = 1280
    public var height = 720
    public var maxFPS = 60
    public var bitrateKbps = 10_000
    /// Must never be 0: the console sizes video packets from it. Without the 9297 probe the reference
    /// client sends 1454 / 1. S-011 live-test-answers.md 0, transport.md 6.4 (corrected).
    /// TODO(spec): T5, the right smaller value for VPN mode.
    public var mtu = 1454
    public var rttMs = 1
    /// VPN mode (Tailscale: 1280-byte path MTU). Keeps the reference value's 46-byte margin below 1280.
    /// Whether the console honours it is unconfirmed (OPEN_QUESTIONS T5).
    public static let vpnMTU = 1234
    public var hevc = false
    /// HDR (HEVC only): RP-StreamingType 3 and `dynamicRange` "HDR". S-019 2.1.
    public var hdr = false
    /// Debug switches for live bisecting (OPEN_QUESTIONS S7). Both on in normal use.
    public var sendInputState = true
    public var sendCongestion = true
    /// Ask the console to hand text entry to the client (keyboard enable messages). S-019 5.1.
    public var textEntry = true
    /// Dynamic bitrate: report real loss in congestion reports (false reports zero). next-phase-answers.md 1.1.
    public var reportLoss = true
    public init() {}

    /// RP-StreamingType for the ctrl request; must agree with `videoCodec`/`dynamicRange`. S-019 2.1.
    var ctrlCodec: SessionMessages.Codec { hevc ? (hdr ? .hevcHDR : .hevc) : .h264 }

    /// Compact JSON + a terminating zero byte, as the spec orders the keys.
    func json(handshakeKey: [UInt8]) -> [UInt8] {
        let resolution = #"[{"resolution":{"width":\#(width),"height":\#(height)},"maxFps":\#(maxFPS),"score":10}]"#
        let network = #"{"bwKbpsSent":\#(bitrateKbps),"bwLoss":0.001000,"mtu":\#(mtu),"rtt":\#(rttMs),"ports":[53,2053]}"#
        let app = #"{"minFps":30,"minBandwidth":0,"extTitleId":"ps3","version":1,"timeLimit":1,"startTimeout":100,"afkTimeout":100,"afkTimeoutDisconnect":100}"#
        let konan = #"{"ps3AccessToken":"accessToken","ps3RefreshToken":"refreshToken"}"#
        let game = #"{"model":"bravia_tv","platform":"android","audioChannels":"5.1","language":"sp","acceptButton":"X","connectedControllers":["xinput","ds3","ds4"],"yuvCoefficient":"bt601","videoEncoderProfile":"hw4.1","audioEncoderProfile":"audio1","adaptiveStreamMode": "resize"}"#
        let user = #"{"onlineId":"psnId","npId":"npId","region":"US","languagesUsed":["en","jp"]}"#
        let key = Data(handshakeKey).base64EncodedString()
        let video = #""videoCodec":"\#(hevc ? "hevc" : "avc")","dynamicRange":"\#(hevc && hdr ? "HDR" : "SDR")""#
        let text =
            #"{"sessionId":"sessionId4321","streamResolutions":\#(resolution),"network":\#(network),"slotId":1,"appSpecification":\#(app),"#
            + #""konan":\#(konan),"requestGameSpecification":\#(game),"userProfile":\#(user),\#(video),"handshakeKey":"\#(key)"}"#
        return Array(text.utf8) + [0]
    }

    /// XOR with the RP-crypt encryption of zeros at counter 0, then base64. crypto.md 1.5, transport.md 6.4.
    func encrypted(crypt: RPCrypt, handshakeKey: [UInt8]) -> String {
        let plain = json(handshakeKey: handshakeKey)
        let pad = crypt.encrypt([UInt8](repeating: 0, count: plain.count), counter: 0)
        return Data(zip(plain, pad).map { $0 ^ $1 }).base64EncodedString()
    }
}
