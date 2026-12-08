import Foundation

/// The 8-digit code the console shows when pairing. UX_SPEC §3.4.
public struct PairingCode: Sendable, Equatable {
    public static let length = 8

    public private(set) var digits: String

    public init(_ text: String = "") {
        digits = String(text.filter { $0.isASCII && $0.isNumber }.prefix(Self.length))
    }

    public var isComplete: Bool { digits.count == Self.length }

    /// Typing or pasting. Non-digits are dropped, extra digits ignored.
    public mutating func append(_ text: String) {
        self = PairingCode(digits + text)
    }

    public mutating func deleteLast() {
        if !digits.isEmpty { digits.removeLast() }
    }

    public mutating func clear() { digits = "" }

    /// The character for box `index` (0-based), or nil if not typed yet.
    public func digit(at index: Int) -> Character? {
        guard index >= 0, index < digits.count else { return nil }
        return digits[digits.index(digits.startIndex, offsetBy: index)]
    }
}
