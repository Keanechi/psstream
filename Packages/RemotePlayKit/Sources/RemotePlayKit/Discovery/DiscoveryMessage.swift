import Foundation

/// The text messages consoles answer on UDP 9302. Layout from docs/protocol/discovery.md,
/// observed in owner capture S-010 (SOURCES.md).
public enum DiscoveryMessage {
    /// Console's discovery and wake port. S-010.
    public static let port: UInt16 = 9302
    /// Sent in every request and echoed in every reply. S-010.
    public static let protocolVersion = "00030010"

    /// Search request: CRLF lines and a closing empty line, exactly as the official app sends it. S-010.
    public static let searchRequest = Data(
        "SRCH * HTTP/1.1\r\ndevice-discovery-protocol-version:\(protocolVersion)\r\n\r\n".utf8
    )

    /// Wake request: LF lines, field order and values as captured. S-010.
    /// TODO(spec): D6. Nothing calls this yet: we don't know where `credential` comes from.
    public static func wakeRequest(credential: String) -> Data {
        let lines = [
            "WAKEUP * HTTP/1.1",
            "client-type:vr",
            "auth-type:R",
            "model:m",
            "app-type:r",
            "user-credential:\(credential)",
            "device-discovery-protocol-version:\(protocolVersion)",
        ]
        return Data(lines.map { $0 + "\n" }.joined().utf8)
    }
}

/// A console's answer to a search. S-010.
public struct DiscoveryResponse: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// `HTTP/1.1 200 Ok`
        case awake
        /// `HTTP/1.1 620 Server Standby` (rest mode)
        case standby
    }

    public var state: State
    public var hostID: String
    public var hostType: String
    public var hostName: String?
    public var systemVersion: String?
    public var requestPort: UInt16?

    public var model: ConsoleModel { ConsoleModel(rawValue: hostType.lowercased()) ?? .ps5 }

    /// Nil for anything that isn't a 200/620 reply carrying `host-id` and `host-type`.
    /// Accepts LF or CRLF line endings.
    public init?(_ data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline)
        guard let status = lines.first?.split(separator: " "), status.count >= 2,
              status[0].hasPrefix("HTTP/") else { return nil }
        switch status[1] {
        case "200": state = .awake
        case "620": state = .standby
        default: return nil
        }
        var fields: [Substring: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            fields[line[..<colon]] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        guard let id = fields["host-id"], !id.isEmpty, let type = fields["host-type"] else { return nil }
        hostID = id
        hostType = type
        hostName = fields["host-name"]
        systemVersion = fields["system-version"]
        requestPort = fields["host-request-port"].flatMap { UInt16($0) }
    }
}
