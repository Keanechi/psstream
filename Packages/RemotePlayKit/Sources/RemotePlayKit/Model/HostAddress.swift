import Foundation

/// A console address the user typed or that discovery found: an IPv4 address or a hostname.
///
/// UX_SPEC §3.3: validation runs as the user types, and Tailscale addresses switch VPN mode on.
public struct HostAddress: Sendable, Hashable, Codable, CustomStringConvertible {
    public enum Kind: Sendable, Hashable, Codable {
        case ipv4(UInt8, UInt8, UInt8, UInt8)
        case hostname
    }

    /// The normalised text (trimmed, hostnames lower-cased).
    public let value: String
    public let kind: Kind

    public var description: String { value }

    /// Returns nil unless `text` is a complete, valid IPv4 address or hostname.
    public init?(_ text: String) {
        guard case .valid(let address) = HostAddress.validate(text) else { return nil }
        self = address
    }

    private init(value: String, kind: Kind) {
        self.value = value
        self.kind = kind
    }

    /// True for the Tailscale CGNAT range 100.64.0.0/10 and MagicDNS names ending in `.ts.net`.
    /// Source: Tailscale docs, see docs/protocol/SOURCES.md (S-001).
    public var isLikelyTailscale: Bool {
        switch kind {
        case .ipv4(let a, let b, _, _):
            return a == 100 && (b & 0b1100_0000) == 0b0100_0000
        case .hostname:
            return value.hasSuffix(".ts.net")
        }
    }

    // MARK: Validation

    public enum Validation: Sendable, Equatable {
        /// Nothing typed yet.
        case empty
        /// Could still become valid with more typing (for example "192.168.").
        case incomplete
        /// Can never become valid by typing more (bad characters, an octet over 255, too many parts).
        case invalid
        case valid(HostAddress)
    }

    public static func validate(_ text: String) -> Validation {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }

        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        guard trimmed.allSatisfy({ allowed.contains($0) }) else { return .invalid }

        let looksNumeric = trimmed.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
        if looksNumeric {
            return validateIPv4(trimmed)
        }
        return validateHostname(trimmed.lowercased())
    }

    private static func validateIPv4(_ text: String) -> Validation {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count > 4 { return .invalid }
        var octets: [UInt8] = []
        for (index, part) in parts.enumerated() {
            if part.isEmpty {
                // An empty trailing part is just "still typing"; an empty middle part ("1..2") is wrong.
                return index == parts.count - 1 ? .incomplete : .invalid
            }
            guard part.count <= 3, let number = Int(part), number <= 255 else { return .invalid }
            octets.append(UInt8(number))
        }
        guard octets.count == 4 else { return .incomplete }
        return .valid(HostAddress(value: text, kind: .ipv4(octets[0], octets[1], octets[2], octets[3])))
    }

    private static func validateHostname(_ text: String) -> Validation {
        guard text.count <= 253 else { return .invalid }
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        for (index, label) in labels.enumerated() {
            let isLast = index == labels.count - 1
            if label.isEmpty {
                return isLast && index > 0 ? .incomplete : .invalid
            }
            if label.count > 63 || label.first == "-" { return .invalid }
            if label.last == "-" { return isLast ? .incomplete : .invalid }
        }
        return .valid(HostAddress(value: text, kind: .hostname))
    }
}
