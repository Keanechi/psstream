import Foundation
import Testing
@testable import RemotePlayKit

/// Layouts from the private clean-room spec session.md, transport.md, input.md (S-011), and protobuf examples from transport.md 6.2.
@Suite("Session and Takion messages")
struct SessionTransportTests {
    @Test func protobufExamplesFromSpec() {
        #expect(Takion.envelope(.heartbeat) == [0x08, 0x03])
        #expect(Takion.envelope(.streamInfoAck) == [0x08, 0x0E])
        #expect(Takion.envelope(.idrRequest) == [0x08, 0x19])
        #expect(Protobuf.varint(300) == [0xAC, 0x02])
    }

    @Test func protobufRoundTrip() throws {
        let big = Takion.big(sessionID: "abc", launchSpec: "spec", publicKey: [4, 1, 2], signature: [9])
        let envelope = try #require(Protobuf.decode(big))
        #expect(envelope.varint(1) == 0)
        let body = try #require(envelope.bytes(2).flatMap(Protobuf.decode))
        #expect(body.varint(1) == 12)
        #expect(body.bytes(2) == Array("abc".utf8))
        #expect(body.bytes(4) == [0, 0, 0, 0])
        #expect(body.bytes(5) == [4, 1, 2])
        #expect(Protobuf.decode([0x08]) == nil)
    }

    @Test func initPacketLayout() {
        let p = Takion.control(tag: 0, chunk: .initChunk, payload: Takion.initPayload(tag: 0x1122_3344))
        #expect(p.count == 33)
        #expect(Array(p[0..<13]) == [UInt8](repeating: 0, count: 13))
        #expect(p[13] == 0x01 && p[14] == 0)
        #expect(readBE16(p, 15) == 20) // payload 16 + 4
        #expect(Array(p[17...]) == [0x11, 0x22, 0x33, 0x44, 0, 1, 0x90, 0, 0, 0x64, 0, 0x64, 0x11, 0x22, 0x33, 0x44])
        #expect(Takion.parseControl(p)?.chunk == 1)
    }

    @Test func initAckValidation() {
        let good = Takion.initPayload(tag: 7) + [UInt8](repeating: 0xCC, count: 32)
        #expect(Takion.parseInitAck(good)?.tag == 7)
        #expect(Takion.parseInitAck(good)?.cookie == [UInt8](repeating: 0xCC, count: 32))
        #expect(Takion.parseInitAck(Takion.initPayload(tag: 0) + [UInt8](repeating: 0, count: 32)) == nil)
    }

    @Test func dataAndAck() throws {
        let payload = Takion.dataPayload(tsn: 42, channel: 9, data: [8, 14])
        #expect(payload == [0, 0, 0, 42, 0, 9, 0, 0, 0, 8, 14])
        #expect(try #require(Takion.parseData(payload)).channel == 9)
        #expect(Takion.parseDataAck(Takion.dataAckPayload(tsn: 42)) == 42)
        #expect(Takion.parseDataAck([0, 0, 0, 1]) == nil)
    }

    @Test func idleInputState() {
        let s = Takion.idleInputState
        #expect(s.count == 28 && s[0] == 0xA0)
        #expect(Array(s[1..<3]) == le(UInt16(32767)))           // gyro 0
        #expect(Array(s[9..<11]) == le(UInt16(39321)))          // accel y = 1 g
        #expect(Array(s[25...]) == [0, 0, 1])
        #expect(Takion.quaternionIdentity == 6 | 255 << 3 | 255 << 12 | 255 << 21)
    }

    @Test func initRequestText() {
        let text = String(decoding: SessionMessages.initRequest(host: "192.0.2.15", registKeyHeader: "3132"), as: UTF8.self)
        #expect(text == "GET /sie/ps5/rp/sess/init HTTP/1.1\r\nHost: 192.0.2.15:9295\r\nUser-Agent: remoteplay Windows\r\nConnection: close\r\nContent-Length: 0\r\nRP-Registkey: 3132\r\nRp-Version: 1.0\r\n\r\n")
    }

    @Test func parsesNonceAndErrors() throws {
        let nonce = Array(UInt8(0xA0)...0xAF)
        let ok = Array("HTTP/1.1 200 OK\r\nRP-Nonce: \(Data(nonce).base64EncodedString())\r\n\r\n".utf8)
        #expect(try SessionMessages.parseInit(ok) == nonce)
        let bad = Array("HTTP/1.1 403 Forbidden\r\nRP-Application-Reason: 80108b10\r\n\r\n".utf8)
        #expect(throws: RegistrationError.console(reason: 0x8010_8B10)) { try SessionMessages.parseInit(bad) }
    }

    @Test func ctrlRequestUsesCounters0to4() throws {
        let crypt = RPCrypt.session(nonce: Array(UInt8(0xA0)...0xAF), morning: PairingTests.hex("00112233445566778899aabbccddeeff"))
        let registKey = Array("12345678".utf8) + [UInt8](repeating: 0, count: 8)
        let text = String(decoding: SessionMessages.ctrlRequest(host: "h", crypt: crypt, registKey: registKey,
                                                                deviceID: SessionMessages.deviceID(random: [UInt8](repeating: 0, count: 16)), codec: .h264), as: UTF8.self)
        #expect(text.contains("RP-Auth: mWc1uK4F4042zdMbXmbfgQ==\r\n")) // crypto.md 6.1 vector
        #expect(text.contains("Connection: keep-alive\r\nContent-Length: 0\r\nRP-Auth:"))
        #expect(text.contains("RP-ControllerType: 3\r\nRP-ClientType: 11\r\n"))
        let did = try #require(text.components(separatedBy: "RP-Did: ").last?.components(separatedBy: "\r\n").first)
        #expect(crypt.decrypt(Array(try #require(Data(base64Encoded: did))), counter: 1).prefix(10) == [0x00, 0x18, 0, 0, 0, 0x07, 0, 0x40, 0, 0x80])
        let streaming = try #require(text.components(separatedBy: "RP-StreamingType: ").last?.components(separatedBy: "\r\n").first)
        #expect(crypt.decrypt(Array(try #require(Data(base64Encoded: streaming))), counter: 4) == [1, 0, 0, 0])
    }

    @Test func ctrlFrames() {
        var buffer = SessionMessages.frame(type: 0x00FE, payload: []) + SessionMessages.frame(type: 0x0033, payload: [1, 2, 3]) + [0, 0]
        let frames = SessionMessages.takeFrames(&buffer) ?? []
        #expect(frames.count == 2 && frames[0].type == 0x00FE && frames[1].payload == [1, 2, 3])
        #expect(buffer == [0, 0])
    }

    @Test func ctrlFrameWithAbsurdLengthIsRejected() {
        var buffer: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x33, 0, 0, 1, 2, 3]
        #expect(SessionMessages.takeFrames(&buffer) == nil)
        #expect(buffer.isEmpty)
        var ok = SessionMessages.frame(type: 0x0033, payload: [UInt8](repeating: 7, count: SessionMessages.maxCtrlPayload))
        #expect(SessionMessages.takeFrames(&ok)?.count == 1)
    }

    @Test func sessionIDRules() {
        #expect(SessionMessages.sessionID(fromDecrypted: [0x4A] + Array("ABCDEFGHIJKLMNOPQRSTUVWX12".utf8)) == "ABCDEFGHIJKLMNOPQRSTUVWX12")
        #expect(SessionMessages.sessionID(fromDecrypted: [0x4A] + Array("short".utf8)) == nil)
        #expect(SessionMessages.sessionID(fromDecrypted: [0x4A] + Array("ABCDEFGHIJKLMNOPQRSTUVW-12".utf8)) == nil)
    }

    @Test func placeholderSessionIDIsRejectedAndFallbackHasSpecShape() {
        // Live from Keane's PS5: 0x10 then "InvalidSessionId" (byte 0 is the length).
        #expect(SessionMessages.sessionID(fromDecrypted: [0x10] + Array("InvalidSessionId".utf8)) == nil)
        let id = SessionMessages.fallbackSessionID(uptime: 12345.9, random: [UInt8](repeating: 0, count: 48))
        #expect(id == "12345" + String(repeating: "A", count: 64))
    }

    @Test func launchSpecIsJSONWithHandshakeKey() throws {
        let key = Array(UInt8(0x50)...0x5F)
        let bytes = LaunchSpec().json(handshakeKey: key)
        #expect(bytes.last == 0)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(bytes.dropLast())) as? [String: Any])
        #expect(object["handshakeKey"] as? String == Data(key).base64EncodedString())
        #expect(object["videoCodec"] as? String == "avc")
        // live-test-answers.md 0: mtu and rtt must never be 0 (a zero MTU is the leading suspect for the console crash).
        let network = try #require(object["network"] as? [String: Any])
        #expect(network["mtu"] as? Int == 1454)
        #expect(network["rtt"] as? Int == 1)
        #expect(network["bwKbpsSent"] as? Int == 10_000)
        let crypt = RPCrypt(bright: key, ambassador: key)
        let encrypted = Array(try #require(Data(base64Encoded: LaunchSpec().encrypted(crypt: crypt, handshakeKey: key))))
        let pad = crypt.encrypt([UInt8](repeating: 0, count: bytes.count), counter: 0)
        #expect(zip(encrypted, pad).map { $0 ^ $1 } == bytes)
    }
}

@Suite("Stream settings → launch spec")
struct LaunchSettingsTests {
    @Test func defaultsAre1080p60HEVC() {
        let spec = StreamSettings().launchSpec
        #expect(spec.width == 1920 && spec.height == 1080 && spec.maxFPS == 60)
        #expect(spec.hevc && spec.bitrateKbps == 15_000)
        #expect(spec.mtu == 1454)
    }

    @Test func choices() {
        var s = StreamSettings()
        s.quality = .p720; s.frameRate = .fps30; s.codec = .h264; s.bitrate = .mbps5
        let spec = s.launchSpec
        #expect(spec.width == 1280 && spec.height == 720 && spec.maxFPS == 30 && !spec.hevc && spec.bitrateKbps == 5_000)
        s.quality = .p2160 // not in the spec yet: falls back to 1080p
        #expect(s.launchSpec.height == 1080)
    }

    @Test func oldSavedSettingsStillDecode() throws {
        let old = #"{"quality":"auto","codec":"automatic","frameRate":60,"menuShortcut":"optionsCreate","touchControls":"ask","haptics":true,"vpnModeForRemote":true,"defaultScaling":"fit","showStatsOverlay":false}"#
        let s = try JSONDecoder().decode(StreamSettings.self, from: Data(old.utf8))
        #expect(s.bitrate == .automatic && s.buttonResponse == .instant)
    }
}
