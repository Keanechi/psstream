import Foundation

/// Minimal proto2 wire format: varints and length-delimited fields only, which is all Takion's
/// envelope needs. Encoding rules: protobuf.dev encoding guide (S-011 transport.md 6 sources).
public enum Protobuf {
    public static func varint(_ value: UInt64) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }

    public static func field(_ number: Int, varint value: UInt64) -> [UInt8] {
        varint(UInt64(number << 3)) + varint(value)
    }

    public static func field(_ number: Int, bytes value: [UInt8]) -> [UInt8] {
        varint(UInt64(number << 3 | 2)) + varint(UInt64(value.count)) + value
    }

    public static func field(_ number: Int, string value: String) -> [UInt8] { field(number, bytes: Array(value.utf8)) }

    public enum Value: Equatable, Sendable {
        case varint(UInt64)
        case bytes([UInt8])
        case fixed32(UInt32)
        case fixed64(UInt64)
    }

    /// All fields in order (repeated fields appear several times). Nil if malformed.
    public static func decode(_ data: [UInt8]) -> [(number: Int, value: Value)]? {
        var out: [(Int, Value)] = []
        var i = 0
        func readVarint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while i < data.count, shift < 64 {
                let byte = data[i]
                i += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
            return nil
        }
        while i < data.count {
            // Field numbers are at most 2^29 - 1 (protobuf.dev), so anything larger is malformed.
            guard let key = readVarint(), key >> 3 <= 0x1FFF_FFFF else { return nil }
            let number = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let v = readVarint() else { return nil }
                out.append((number, .varint(v)))
            case 1:
                guard i + 8 <= data.count else { return nil }
                out.append((number, .fixed64(data[i..<i + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) })))
                i += 8
            case 2:
                // Compare in UInt64 first: a huge varint would trap in Int() or overflow i + length.
                guard let raw = readVarint(), raw <= UInt64(data.count - i) else { return nil }
                let length = Int(raw)
                out.append((number, .bytes(Array(data[i..<i + length]))))
                i += length
            case 5:
                guard i + 4 <= data.count else { return nil }
                out.append((number, .fixed32(data[i..<i + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) })))
                i += 4
            default:
                return nil
            }
        }
        return out
    }
}

extension Array where Element == (number: Int, value: Protobuf.Value) {
    func varint(_ number: Int) -> UInt64? {
        for f in self where f.number == number { if case .varint(let v) = f.value { return v } }
        return nil
    }
    func bytes(_ number: Int) -> [UInt8]? {
        for f in self where f.number == number { if case .bytes(let v) = f.value { return v } }
        return nil
    }
    func allBytes(_ number: Int) -> [[UInt8]] {
        compactMap { f in if f.number == number, case .bytes(let v) = f.value { return v } else { return nil } }
    }
}
