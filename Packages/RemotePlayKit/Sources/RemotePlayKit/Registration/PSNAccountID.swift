import Foundation

/// The numeric PSN account ID that pairing needs. S-013.
public enum PSNAccountID {
    /// Accepts the decimal number or the 12-character base64 of its 8 little-endian bytes.
    public static func parse(_ text: String) -> UInt64? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed.allSatisfy(\.isNumber) { return UInt64(trimmed) }
        guard let data = Data(base64Encoded: trimmed), data.count == 8 else { return nil }
        return data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
    }

    /// 8 bytes little-endian, base64: the `Np-AccountId` form. S-013.
    public static func base64(_ id: UInt64) -> String {
        withUnsafeBytes(of: id.littleEndian) { Data($0) }.base64EncodedString()
    }
}
