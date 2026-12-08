import Foundation
import Testing
@testable import RemotePlayKit

/// Golden packets shaped like owner capture S-010, with made-up id, name and credential.
@Suite("Discovery messages (docs/protocol/discovery.md)")
struct DiscoveryMessageTests {
    static let standbyReply = "HTTP/1.1 620 Server Standby\nhost-id:0A1B2C3D4E5F\nhost-type:PS5\nhost-name:Example-PS5\nhost-request-port:997\ndevice-discovery-protocol-version:00030010\nsystem-version:14230000\n"
    static let awakeReply = standbyReply.replacingOccurrences(of: "620 Server Standby", with: "200 Ok")

    @Test func searchRequestMatchesCapture() {
        let expected = "SRCH * HTTP/1.1\r\ndevice-discovery-protocol-version:00030010\r\n\r\n"
        #expect(DiscoveryMessage.searchRequest == Data(expected.utf8))
        #expect(DiscoveryMessage.searchRequest.count == 63)
    }

    @Test func wakeRequestMatchesCapture() {
        let expected = "WAKEUP * HTTP/1.1\nclient-type:vr\nauth-type:R\nmodel:m\napp-type:r\nuser-credential:-1234567890\ndevice-discovery-protocol-version:00030010\n"
        #expect(DiscoveryMessage.wakeRequest(credential: "-1234567890") == Data(expected.utf8))
    }

    @Test func parsesStandbyReply() throws {
        let reply = try #require(DiscoveryResponse(Data(Self.standbyReply.utf8)))
        #expect(reply.state == .standby)
        #expect(reply.hostID == "0A1B2C3D4E5F")
        #expect(reply.hostType == "PS5")
        #expect(reply.model == .ps5)
        #expect(reply.hostName == "Example-PS5")
        #expect(reply.requestPort == 997)
        #expect(reply.systemVersion == "14230000")
    }

    @Test func parsesAwakeReplyWithCRLF() throws {
        let crlf = Self.awakeReply.replacingOccurrences(of: "\n", with: "\r\n")
        let reply = try #require(DiscoveryResponse(Data(crlf.utf8)))
        #expect(reply.state == .awake)
        #expect(reply.hostName == "Example-PS5")
    }

    @Test(arguments: [
        "SRCH * HTTP/1.1\r\ndevice-discovery-protocol-version:00030010\r\n\r\n", // our own broadcast echoed back
        "HTTP/1.1 404 Not Found\nhost-id:0A1B2C3D4E5F\nhost-type:PS5\n",
        "HTTP/1.1 200 Ok\nhost-type:PS5\n", // no host-id
        "",
    ])
    func rejectsNonReplies(text: String) {
        #expect(DiscoveryResponse(Data(text.utf8)) == nil)
    }

    @Test func rejectsBinaryPairingProbe() {
        #expect(DiscoveryResponse(Data([0x52, 0x45, 0x53, 0x33, 0x01, 0x01, 0x00])) == nil)
    }
}

@Suite("VPN mode detection")
struct NetworkPathTests {
    static func ip(_ s: String) -> UInt32 { s.split(separator: ".").reduce(0) { $0 << 8 | UInt32($1)! } }
    let wifi = NetworkPath.Interface(name: "en0", address: ip("192.0.2.26"), netmask: ip("255.255.255.0"))
    let cellular = NetworkPath.Interface(name: "pdp_ip0", address: ip("10.12.34.56"), netmask: ip("255.255.255.255"))
    let tailscale = NetworkPath.Interface(name: "utun4", address: ip("100.64.0.14"), netmask: ip("255.192.0.0"))

    @Test func homeWiFiIsLocal() {
        #expect(NetworkPath.isLocal(Self.ip("192.0.2.15"), interfaces: [wifi, tailscale]))
    }

    @Test func cellularViaTailscaleSubnetRouteIsRemote() {
        #expect(!NetworkPath.isLocal(Self.ip("192.0.2.15"), interfaces: [cellular, tailscale]))
    }

    @Test func tailscaleAddressIsNeverLocal() {
        #expect(!NetworkPath.isLocal(Self.ip("100.84.12.7"), interfaces: [wifi, tailscale]))
    }

    @Test func vpnLaunchSpecUsesSmallerMTU() {
        #expect(StreamSettings().launchSpec(vpn: true).mtu == 1234)
        #expect(StreamSettings().launchSpec(vpn: false).mtu == 1454)
    }
}

@Suite("VPN mode: our own packets fit a 1280 tunnel")
struct VPNPacketSizeTests {
    @Test func bigFitsWithoutFragmenting() {
        let key = [UInt8](repeating: 7, count: 16)
        let spec = StreamSettings().launchSpec(vpn: true).encrypted(crypt: RPCrypt(bright: key, ambassador: key), handshakeKey: key)
        let big = Takion.big(sessionID: String(repeating: "A", count: 78), launchSpec: spec,
                             publicKey: [UInt8](repeating: 4, count: 65), signature: [UInt8](repeating: 1, count: 32))
        let chunks = Takion.dataChunks(firstTSN: 10, channel: 1, data: big, limit: LaunchSpec.vpnMTU - 50)
        #expect(chunks.count >= 2)
        for (i, c) in chunks.enumerated() {
            let packet = Takion.control(tag: 1, chunk: .data, flags: c.flags, payload: c.payload)
            #expect(packet.count + 28 < 1280, "chunk \(i) datagram is \(packet.count) bytes") // + IPv4/UDP headers
            #expect(c.flags == (i == chunks.count - 1 ? 1 : 0))
            #expect(readBE32(c.payload, 0) == 10 + UInt32(i))
        }
        // Reassembling (first keeps the type byte at 8, continuations start data at 8) gives BIG back.
        let data = chunks.enumerated().flatMap { i, c in Array(c.payload[(i == 0 ? 9 : 8)...]) }
        #expect(data == big)
        // Small messages stay one chunk, flag 1, unchanged layout.
        let one = Takion.dataChunks(firstTSN: 5, channel: 1, data: [8, 3], limit: 1184)
        #expect(one.count == 1 && one[0].flags == 1 && one[0].payload == Takion.dataPayload(tsn: 5, channel: 1, data: [8, 3]))
    }
}
