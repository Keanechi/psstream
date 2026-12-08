import Testing
@testable import RemotePlayKit

@Suite("HostAddress validation (UX_SPEC 3.3)")
struct HostAddressTests {
    @Test(arguments: ["192.168.1.20", "10.0.0.1", "0.0.0.0", "255.255.255.255", " 192.168.1.20 "])
    func validIPv4(_ text: String) throws {
        let address = try #require(HostAddress(text))
        guard case .ipv4 = address.kind else {
            Issue.record("Expected IPv4 for \(text)")
            return
        }
    }

    @Test(arguments: ["console.local", "my-ps5.tail1234.ts.net", "ps5", "Living-Room.lan"])
    func validHostnames(_ text: String) throws {
        let address = try #require(HostAddress(text))
        #expect(address.kind == .hostname)
        #expect(address.value == address.value.lowercased())
    }

    @Test(arguments: ["192.168.", "192.168.1", "192", "console.", "my-"])
    func incompleteWhileTyping(_ text: String) {
        #expect(HostAddress.validate(text) == .incomplete)
    }

    @Test(arguments: ["192.168.1.256", "1.2.3.4.5", "1..2.3", "http://x", "a b", "-ps5", "ps5..local", "1234.1.1.1"])
    func invalid(_ text: String) {
        #expect(HostAddress.validate(text) == .invalid)
    }

    @Test func emptyIsNotAnError() {
        #expect(HostAddress.validate("") == .empty)
        #expect(HostAddress.validate("   ") == .empty)
    }

    @Test(arguments: [
        ("100.64.0.1", true),
        ("100.84.12.7", true),
        ("100.127.255.255", true),
        ("100.63.255.255", false),
        ("100.128.0.0", false),
        ("192.168.1.20", false),
        ("box.tail1234.ts.net", true),
        ("console.local", false),
    ])
    func tailscaleDetection(_ text: String, _ expected: Bool) throws {
        let address = try #require(HostAddress(text))
        #expect(address.isLikelyTailscale == expected)
    }
}
