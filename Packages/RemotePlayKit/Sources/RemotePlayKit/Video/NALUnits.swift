import Foundation

/// H.264 NAL unit helpers. Byte formats come from the public ITU-T H.264 spec (S-007):
/// Annex B uses start codes (00 00 01 or 00 00 00 01) between units, while VideoToolbox wants
/// AVCC: each unit prefixed by its length as a 4-byte big-endian integer.
/// The console's video packet framing is still unknown (OPEN_QUESTIONS); these helpers cover
/// what happens after a whole access unit has been reassembled.
public enum H264NALType: UInt8, Sendable {
    // ITU-T H.264 Table 7-1 (S-007).
    case slice = 1
    case idr = 5
    case sei = 6
    case sps = 7
    case pps = 8
    case accessUnitDelimiter = 9

    /// The type lives in the low 5 bits of the first header byte.
    public static func of(_ nal: Data) -> UInt8? {
        nal.first.map { $0 & 0x1F }
    }
}

public enum VideoCodec: Sendable, Equatable {
    case h264, hevc
}

/// HEVC NAL unit types, ITU-T H.265 Table 7-1 (S-016): the type is bits 1..6 of the first header byte.
public enum HEVCNALType {
    public static let vps: UInt8 = 32, sps: UInt8 = 33, pps: UInt8 = 34, accessUnitDelimiter: UInt8 = 35
    public static func of(_ nal: Data) -> UInt8? { nal.first.map { ($0 >> 1) & 0x3F } }

    /// True for a Main 10 SPS. H.265 7.3.2.2 / 7.3.3: after the 2-byte NAL header comes one byte of
    /// VPS id / sub-layers / nesting, then general_profile_space(2) tier(1) profile_idc(5); Main 10 is
    /// profile_idc 2 (A.3.3). No emulation-prevention byte can sit this early. S-016.
    public static func isMain10(sps: Data) -> Bool {
        let b = [UInt8](sps.prefix(4))
        return b.count == 4 && of(sps) == self.sps && b[3] & 0x1F == 2
    }
}

public enum AnnexB {
    static let startCode: [UInt8] = [0, 0, 0, 1]

    /// Splits an Annex B byte stream into NAL units (without start codes). Accepts 3- and 4-byte start codes.
    public static func split(_ data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var units: [Data] = []
        var unitStart: Int?
        var i = 0
        while i + 2 < bytes.count {
            if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                if let start = unitStart {
                    // A 4-byte start code leaves a trailing zero on the previous unit.
                    var end = i
                    if end > start, bytes[end - 1] == 0 { end -= 1 }
                    if end > start { units.append(Data(bytes[start..<end])) }
                }
                i += 3
                unitStart = i
            } else {
                i += 1
            }
        }
        if let start = unitStart, start < bytes.count {
            units.append(Data(bytes[start...]))
        }
        return units
    }

    /// True when the access unit carries an SPS of its own. Parameter sets lead the unit, so only the first
    /// 512 bytes are scanned (ponytail: keeps the per-frame cost flat; widen if a console puts SEI first).
    public static func hasParameterSets(_ frame: [UInt8], codec: VideoCodec) -> Bool {
        leadingTypes(frame, codec: codec).contains(codec == .h264 ? H264NALType.sps.rawValue : HEVCNALType.sps)
    }

    /// True for a keyframe: H.264 IDR (type 5, Table 7-1) or HEVC IRAP (types 16...21, H.265 Table 7-1). S-007, S-016.
    public static func isKeyframe(_ frame: [UInt8], codec: VideoCodec) -> Bool {
        leadingTypes(frame, codec: codec).contains { codec == .h264 ? $0 == H264NALType.idr.rawValue : (16...21).contains($0) }
    }

    private static func leadingTypes(_ frame: [UInt8], codec: VideoCodec) -> [UInt8] {
        split(Data(frame.prefix(512))).compactMap { codec == .h264 ? H264NALType.of($0) : HEVCNALType.of($0) }
    }

    /// Joins NAL units into an Annex B stream with 4-byte start codes.
    public static func join(_ units: [Data]) -> Data {
        var out = Data()
        for unit in units {
            out.append(contentsOf: startCode)
            out.append(unit)
        }
        return out
    }
}

public enum AVCC {
    /// Prefixes each unit with its 4-byte big-endian length.
    public static func join(_ units: [Data]) -> Data {
        var out = Data()
        for unit in units {
            let n = UInt32(unit.count).bigEndian
            withUnsafeBytes(of: n) { out.append(contentsOf: $0) }
            out.append(unit)
        }
        return out
    }

    /// Splits length-prefixed units. Stops at the first malformed length.
    public static func split(_ data: Data, lengthSize: Int = 4) -> [Data] {
        let bytes = [UInt8](data)
        var units: [Data] = []
        var i = 0
        while i + lengthSize <= bytes.count {
            var length = 0
            for b in bytes[i..<(i + lengthSize)] { length = length << 8 | Int(b) }
            i += lengthSize
            guard length > 0, i + length <= bytes.count else { break }
            units.append(Data(bytes[i..<(i + length)]))
            i += length
        }
        return units
    }
}
