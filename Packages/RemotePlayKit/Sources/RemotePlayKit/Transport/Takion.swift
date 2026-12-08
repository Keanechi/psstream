import Foundation

/// Takion: the UDP stream transport on port 9296. Spec: private clean-room spec transport.md (S-011).
public enum Takion {
    public static let port: UInt16 = 9296            // transport.md 1
    public static let version: UInt64 = 12           // PS5, transport.md 1
    static let receiveWindow: UInt32 = 0x0001_9000   // transport.md 4, 5.4
    static let streams: UInt16 = 100                 // transport.md 4

    enum PacketType: UInt8 { case control = 0, inputHistory = 1, video = 2, audio = 3, congestion = 5, inputState = 6 }
    enum Chunk: UInt8 { case data = 0x00, initChunk = 0x01, initAck = 0x02, dataAck = 0x03, cookie = 0x0A, cookieAck = 0x0B }

    /// (MAC offset, key-position offset) per packet type. transport.md 2.
    static func fieldOffsets(_ type: UInt8) -> (mac: Int, keyPosition: Int)? {
        switch type {
        case 0: (5, 9)
        case 1, 6: (8, 4)
        case 2, 3: (10, 14)
        case 5: (7, 11)
        default: nil
        }
    }

    /// Control packet: 0x00, tag, MAC, key position, chunk type, flags, chunk length (payload + 4), payload. transport.md 3.
    static func control(tag: UInt32, chunk: Chunk, flags: UInt8 = 0, payload: [UInt8]) -> [UInt8] {
        [0x00] + be(tag) + [0, 0, 0, 0] + [0, 0, 0, 0] + [chunk.rawValue, flags] + be(UInt16(payload.count + 4)) + payload
    }

    struct ControlPacket: Equatable {
        var tag: UInt32
        var chunk: UInt8
        var flags: UInt8
        var payload: [UInt8]
    }

    /// Nil unless it is a well-formed control packet (chunk length + 12 == packet length − 1). transport.md 3.
    static func parseControl(_ p: [UInt8]) -> ControlPacket? {
        guard p.count >= 17, p[0] & 0x0F == 0 else { return nil }
        let length = Int(readBE16(p, 15))
        guard length + 12 == p.count - 1 else { return nil }
        return ControlPacket(tag: readBE32(p, 1), chunk: p[13], flags: p[14], payload: Array(p[17...]))
    }

    /// INIT payload: tag, window, out streams, in streams, initial TSN (= tag). transport.md 4.
    static func initPayload(tag: UInt32) -> [UInt8] {
        be(tag) + be(receiveWindow) + be(streams) + be(streams) + be(tag)
    }

    /// INIT_ACK → (console tag, cookie). Rejects tag 0 and bad stream counts. transport.md 4.
    static func parseInitAck(_ payload: [UInt8]) -> (tag: UInt32, cookie: [UInt8])? {
        guard payload.count >= 48 else { return nil }
        let tag = readBE32(payload, 0)
        let outbound = readBE16(payload, 8)
        let inbound = readBE16(payload, 10)
        guard tag != 0, (1...100).contains(outbound), inbound >= 100 else { return nil }
        return (tag, Array(payload[16..<48]))
    }

    /// DATA payload: TSN, channel, 0, data type, data. transport.md 5.
    static func dataPayload(tsn: UInt32, channel: UInt16, dataType: UInt8 = 0, data: [UInt8]) -> [UInt8] {
        be(tsn) + be(channel) + [0, 0, dataType] + data
    }

    /// Splits a message into DATA chunk payloads that fit `limit` bytes of packet (MTU − 50): the first keeps
    /// the data-type byte (17 + 9 header bytes), continuations drop it (17 + 8). Returns (payload, flags);
    /// flags 1 only on the last. S-011 transport.md 5.1, live-test-answers.md 0.
    static func dataChunks(firstTSN: UInt32, channel: UInt16, dataType: UInt8 = 0, data: [UInt8], limit: Int) -> [(payload: [UInt8], flags: UInt8)] {
        if 26 + data.count <= limit { return [(dataPayload(tsn: firstTSN, channel: channel, dataType: dataType, data: data), 1)] }
        var out: [(payload: [UInt8], flags: UInt8)] = []
        var rest = data[...]
        var tsn = firstTSN
        var first = true
        while !rest.isEmpty {
            let room = limit - (first ? 26 : 25)
            let part = Array(rest.prefix(room))
            rest = rest.dropFirst(part.count)
            let header = be(tsn) + be(channel) + [0, 0] + (first ? [dataType] : [])
            out.append((header + part, rest.isEmpty ? 1 : 0))
            tsn &+= 1
            first = false
        }
        return out
    }

    struct Data: Equatable {
        var tsn: UInt32
        var channel: UInt16
        var dataType: UInt8
        var data: [UInt8]
    }

    static func parseData(_ payload: [UInt8]) -> Data? {
        guard payload.count >= 9 else { return nil }
        return Data(tsn: readBE32(payload, 0), channel: readBE16(payload, 4), dataType: payload[8], data: Array(payload[9...]))
    }

    /// DATA_ACK: cumulative TSN, window, 0 gap blocks, 0 duplicates. transport.md 5.4.
    static func dataAckPayload(tsn: UInt32) -> [UInt8] { be(tsn) + be(receiveWindow) + [0, 0, 0, 0] }

    static func parseDataAck(_ payload: [UInt8]) -> UInt32? {
        guard payload.count >= 12, payload.count == 12 + 4 * Int(readBE16(payload, 8)) else { return nil }
        return readBE32(payload, 0)
    }

    // MARK: Protobuf envelope (transport.md 6)

    enum Kind: UInt64 {
        case big = 0, bang = 1, heartbeat = 3, corruptFrame = 5, disconnect = 8, streamInfo = 13, streamInfoAck = 14
        case connectionQuality = 16, controllerConnection = 21, idrRequest = 25
    }

    static func envelope(_ kind: Kind, field: Int? = nil, _ body: [UInt8] = []) -> [UInt8] {
        Protobuf.field(1, varint: kind.rawValue) + (field.map { Protobuf.field($0, bytes: body) } ?? [])
    }

    /// BIG (client hello), envelope field 2. transport.md 6.3.
    static func big(sessionID: String, launchSpec: String, publicKey: [UInt8], signature: [UInt8]) -> [UInt8] {
        envelope(.big, field: 2,
                 Protobuf.field(1, varint: version) + Protobuf.field(2, string: sessionID) + Protobuf.field(3, string: launchSpec)
                 + Protobuf.field(4, bytes: [0, 0, 0, 0]) + Protobuf.field(5, bytes: publicKey) + Protobuf.field(6, bytes: signature))
    }

    /// CONTROLLERCONNECTION: connected, type 6 (DualSense). transport.md 6.7.
    static let controllerConnection = envelope(.controllerConnection, field: 22, Protobuf.field(2, varint: 1) + Protobuf.field(3, varint: 6))
    /// Client STREAMINFO with its mic header: 1 ch, 16 bit, 48 kHz, 480 samples, unknown = 1. media.md 4.1.
    static let micStreamInfo = envelope(.streamInfo, field: 15, Protobuf.field(2, bytes: [1, 16] + be(UInt32(48_000)) + be(UInt32(480)) + be(UInt32(1))))
    static let disconnect = envelope(.disconnect, field: 10, Protobuf.field(1, string: "Client Disconnecting"))

    // MARK: Input state keep-alive (input.md 1-2)

    /// Idle pad: sticks 0, gyro 0, accel (0, 1, 0), identity orientation, PS5 trailer 00 00 01. input.md 2.
    static let idleInputState: [UInt8] = {
        let gyroZero = le(UInt16(65535 * 30 / 60))
        let accel = { (g: Double) in le(UInt16(65535 * (g + 5) / 10)) }
        return [0xA0] + gyroZero + gyroZero + gyroZero + accel(0) + accel(1) + accel(0)
            + le(quaternionIdentity) + [UInt8](repeating: 0, count: 8) + [0, 0, 1]
    }()

    /// (0, 0, 0, 1) compressed: largest = w (index 3, positive), others → 255 each. input.md 2.2.
    static let quaternionIdentity: UInt32 = {
        let half = 1 / 2.0.squareRoot()
        let other = UInt32((0 + half) * 511 / (2 * half))
        return 0 | (3 << 1) | (other << 3) | (other << 12) | (other << 21)
    }()
}

// MARK: Byte helpers

func be(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
func be(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
func le(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
func le(_ v: UInt32) -> [UInt8] { be(v).reversed() }
func readBE16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) << 8 | UInt16(b[i + 1]) }
func readBE32(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3]) }
