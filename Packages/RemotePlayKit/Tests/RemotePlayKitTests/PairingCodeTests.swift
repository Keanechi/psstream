import Testing
@testable import RemotePlayKit

@Suite("Pairing code entry (UX_SPEC 3.4)")
struct PairingCodeTests {
    @Test func pasteKeepsOnlyDigitsAndCapsAtEight() {
        let code = PairingCode("1234-5678 9")
        #expect(code.digits == "12345678")
        #expect(code.isComplete)
    }

    @Test func typingAndDeleting() {
        var code = PairingCode()
        code.append("4")
        code.append("2")
        #expect(code.digits == "42")
        #expect(code.digit(at: 1) == "2")
        #expect(code.digit(at: 2) == nil)
        code.deleteLast()
        #expect(code.digits == "4")
        code.clear()
        code.deleteLast()
        #expect(code.digits.isEmpty)
        #expect(!code.isComplete)
    }
}
