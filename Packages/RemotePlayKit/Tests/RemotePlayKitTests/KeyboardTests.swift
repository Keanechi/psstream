import Testing
@testable import RemotePlayKit

/// Client-side text entry. S-019 5 (next-phase-answers.md), session.md 4.3.
@Suite("Keyboard text entry")
struct KeyboardTests {
    typealias K = SessionMessages.Keyboard

    @Test func enableMessages() {
        #expect(K.enable == [0, 0, 0, 1, 0, 0, 0x05, 0xae, 0, 0, 0, 0, 0, 0, 0, 0])
        #expect(K.enableToggle == [1])
        #expect(StreamSettings().launchSpec.textEntry)
    }

    @Test func openedCarriesTheCurrentText() {
        let text = Array("héllo".utf8)
        let payload = [UInt8](repeating: 0xAA, count: 28) + be(UInt32(text.count)) + text
        #expect(K.openedText(payload) == "héllo")
        #expect(K.openedText([UInt8](repeating: 0, count: 28) + be(UInt32(0))) == "")
        #expect(K.openedText([UInt8](repeating: 0, count: 28) + be(UInt32(10)) + [1, 2]) == nil)  // length past the end
        #expect(K.openedText([UInt8](repeating: 0, count: 28) + be(UInt32.max)) == nil)
        #expect(K.openedText([1, 2, 3]) == nil)
    }

    @Test func changedText() {
        let text = Array("ok".utf8)
        let payload = [UInt8](repeating: 0, count: 36) + be(UInt32(text.count)) + text
        #expect(K.changedText(payload) == "ok")
        #expect(K.changedText([UInt8](repeating: 0, count: 36) + be(UInt32(3)) + [1]) == nil)
        #expect(K.changedText([UInt8](repeating: 0, count: 39)) == nil)
    }

    @Test func setTextLayout() {
        let m = K.setText(counter: 3, "ab")
        #expect(m.count == 38)
        #expect(Array(m[0..<4]) == [0, 0, 0, 3])
        #expect(Array(m[4..<8]) == [0, 0, 0, 2])
        #expect(m[8..<32].allSatisfy { $0 == 0 })
        #expect(Array(m[32..<36]) == [0, 0, 0, 2])
        #expect(Array(m[36...]) == Array("ab".utf8))
    }

    @Test func closeAcceptOrCancel() {
        #expect(K.close(accept: true) == [0, 0, 0, 0])
        #expect(K.close(accept: false) == [0, 0, 0, 1])
    }
}
