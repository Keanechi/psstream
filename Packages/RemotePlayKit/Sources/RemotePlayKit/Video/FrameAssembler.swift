import Foundation

/// Reed-Solomon erasure code over GF(2^8), poly 0x11D, Cauchy matrix 1 / (i XOR (m + j)).
/// Spec: private clean-room spec media.md 3.3 (S-011).
enum CauchyRS {
    static let (exp, log): ([UInt8], [Int]) = {
        var exp = [UInt8](repeating: 0, count: 512)
        var log = [Int](repeating: 0, count: 256)
        var x = 1
        for i in 0..<255 {
            exp[i] = UInt8(x)
            log[x] = i
            x <<= 1
            if x & 0x100 != 0 { x ^= 0x11D }
        }
        for i in 255..<512 { exp[i] = exp[i - 255] }
        return (exp, log)
    }()

    static func mul(_ a: UInt8, _ b: UInt8) -> UInt8 {
        a == 0 || b == 0 ? 0 : exp[log[Int(a)] + log[Int(b)]]
    }

    static func inv(_ a: UInt8) -> UInt8 { exp[255 - log[Int(a)]] }

    /// Row r of the (k + m) × k generator: identity for sources, Cauchy for parity.
    static func row(_ r: Int, k: Int, m: Int) -> [UInt8] {
        if r < k { return (0..<k).map { $0 == r ? 1 : 0 } }
        let i = r - k
        return (0..<k).map { j in inv(UInt8(i ^ (m + j))) }
    }

    /// Parity unit i from full-size source units. media.md 3.3.
    static func encode(sources: [[UInt8]], parity i: Int, m: Int) -> [UInt8] {
        let coefficients = row(sources.count + i, k: sources.count, m: m)
        var out = [UInt8](repeating: 0, count: sources[0].count)
        for (j, source) in sources.enumerated() {
            let c = coefficients[j]
            for b in 0..<out.count { out[b] ^= mul(c, source[b]) }
        }
        return out
    }

    /// Recover all k sources from any k known units (index → full-size data). Nil if not solvable.
    static func decode(known: [Int: [UInt8]], k: Int, m: Int) -> [[UInt8]]? {
        let picked = known.keys.sorted().prefix(k)
        guard picked.count == k, let size = known.first?.value.count else { return nil }
        var a = picked.map { row($0, k: k, m: m) }
        var inverse = (0..<k).map { r in (0..<k).map { $0 == r ? UInt8(1) : 0 } }
        // Gauss-Jordan over GF(2^8).
        for col in 0..<k {
            guard let pivot = (col..<k).first(where: { a[$0][col] != 0 }) else { return nil }
            a.swapAt(col, pivot); inverse.swapAt(col, pivot)
            let scale = inv(a[col][col])
            for j in 0..<k { a[col][j] = mul(a[col][j], scale); inverse[col][j] = mul(inverse[col][j], scale) }
            for r in 0..<k where r != col && a[r][col] != 0 {
                let f = a[r][col]
                for j in 0..<k { a[r][j] ^= mul(f, a[col][j]); inverse[r][j] ^= mul(f, inverse[col][j]) }
            }
        }
        let rows = picked.map { known[$0]! }
        return (0..<k).map { s in
            var out = [UInt8](repeating: 0, count: size)
            for (t, data) in rows.enumerated() where inverse[s][t] != 0 {
                let c = inverse[s][t]
                for b in 0..<size { out[b] ^= mul(c, data[b]) }
            }
            return out
        }
    }
}

/// One video unit after decryption. Unit fields from the unit info word, transport.md 7.1.
public struct VideoUnit: Sendable, Equatable {
    public var frameIndex: UInt16
    public var unitIndex: Int
    public var totalUnits: Int
    public var fecUnits: Int
    public var data: [UInt8]

    /// Unit info word: index 31..21, total − 1 20..10, FEC count 9..0.
    public init(frameIndex: UInt16, unitInfo: UInt32, data: [UInt8]) {
        self.frameIndex = frameIndex
        unitIndex = Int(unitInfo >> 21)
        totalUnits = Int((unitInfo >> 10) & 0x7FF) + 1
        fecUnits = Int(unitInfo & 0x3FF)
        self.data = data
    }

    public init(frameIndex: UInt16, unitIndex: Int, totalUnits: Int, fecUnits: Int, data: [UInt8]) {
        self.frameIndex = frameIndex; self.unitIndex = unitIndex; self.totalUnits = totalUnits; self.fecUnits = fecUnits; self.data = data
    }
}

/// Builds Annex B frames from units, using FEC when sources are missing. media.md 3.1-3.4.
public struct FrameAssembler: Sendable {
    public enum Event: Sendable, Equatable {
        case frame(index: UInt16, data: [UInt8], usedFEC: Bool)
        /// Frames `from...to` couldn't be built: send CORRUPTFRAME. media.md 3.4.
        case lost(from: UInt16, to: UInt16)
    }

    private var current: UInt16?
    private var units: [Int: [UInt8]] = [:]
    private var total = 0
    private var fec = 0
    private var flushed = false
    /// Last frame built: a jump's CORRUPTFRAME range starts after it, as the spec says (media.md 3.4), so it
    /// can overlap a frame already reported lost.
    private var lastComplete: UInt16?
    /// Frames that couldn't be built or never arrived, each counted once (the CORRUPTFRAME ranges can overlap).
    public private(set) var framesLost = 0
    /// Video units that never arrived, for the congestion report's "lost" count (transport.md 8).
    /// Missing indices below the highest one seen per frame, plus every unit of a lost frame.
    public private(set) var unitsLost = 0

    public init() {}

    public mutating func add(_ unit: VideoUnit) -> [Event] {
        var events: [Event] = []
        if let current, unit.frameIndex != current {
            guard Int16(bitPattern: unit.frameIndex &- current) > 0 else { return [] } // older frame
            if !flushed { events += build(force: true) }
            // A jump past frames we never saw. Not for the very first frame. media.md 3.4.
            if let lastComplete, unit.frameIndex &- lastComplete > 1, unit.frameIndex != 1 {
                let from = lastComplete &+ 1, to = unit.frameIndex &- 1
                if !events.contains(.lost(from: from, to: to)), Int16(bitPattern: to &- from) >= 0 {
                    events.append(.lost(from: from, to: to))
                }
            }
            // Frames we never saw a unit of. Their unit count is unknown; the previous frame's is the estimate
            // (OPEN_QUESTIONS B3).
            if unit.frameIndex &- current > 1 {
                framesLost += Int(unit.frameIndex &- current &- 1)
                unitsLost += Int(unit.frameIndex &- current &- 1) * total
            }
            start(unit)
        } else if current == nil {
            start(unit)
        }
        // At most 512 units per frame (media.md 3.1); fec < total keeps k ≥ 1. Anything else is reported lost.
        guard !flushed, total <= Self.maxUnits, fec < total else {
            if !flushed, current == unit.frameIndex { events += build(force: true) }
            return events
        }
        guard unit.unitIndex < total, units[unit.unitIndex] == nil else { return events }
        units[unit.unitIndex] = unit.data
        let k = total - fec
        let sourcesHere = (0..<k).allSatisfy { units[$0] != nil }
        if sourcesHere || (unit.unitIndex == total - 1 && units.count >= k) { events += build(force: false) }
        return events
    }

    private mutating func start(_ unit: VideoUnit) {
        current = unit.frameIndex
        units = [:]
        total = unit.totalUnits
        fec = unit.fecUnits
        flushed = false
    }

    static let maxUnits = 512

    private mutating func build(force: Bool) -> [Event] {
        guard let index = current else { return [] }
        flushed = true
        let k = total - fec
        guard k > 0, total <= Self.maxUnits, units.count >= k, let size = fullSize(), size >= 2 else {
            guard force || units.count < k else { return [] }
            unitsLost += max(0, total - units.count)
            framesLost += 1
            return [.lost(from: index, to: index)]
        }
        var usedFEC = false
        var sources: [[UInt8]]
        if (0..<k).allSatisfy({ units[$0] != nil }) {
            sources = (0..<k).map { units[$0]! }
        } else if total > 256 {
            // FEC needs k + m ≤ 256 so every Cauchy index (i XOR (m + j)) stays inside GF(2^8) (media.md 3.3).
            unitsLost += total - units.count
            framesLost += 1
            return [.lost(from: index, to: index)]
        } else {
            // Every unit exactly U long: short ones zero-padded, overlong ones cut (decode indexes 0..<U).
            let padded = units.mapValues { Array($0.prefix(size)) + [UInt8](repeating: 0, count: max(0, size - $0.count)) }
            guard let recovered = CauchyRS.decode(known: padded, k: k, m: fec) else {
                unitsLost += total - units.count
                framesLost += 1
                return [.lost(from: index, to: index)]
            }
            usedFEC = true
            // Received units keep their real length; recovered ones are U − padding count. media.md 3.2.
            sources = (0..<k).map { j in
                if let got = units[j] { return got }
                let pad = Int(recovered[j][0]) << 8 | Int(recovered[j][1])
                return Array(recovered[j].prefix(max(2, size - pad)))
            }
        }
        unitsLost += max(0, (units.keys.max() ?? -1) + 1 - units.count)
        var frame: [UInt8] = []
        for source in sources where source.count >= 2 { frame += source[2...] }
        lastComplete = index
        return [.frame(index: index, data: frame, usedFEC: usedFEC)]
    }

    /// U from any unit: source = length + its padding count, FEC = its length. media.md 3.1.
    private func fullSize() -> Int? {
        let k = total - fec
        if let (i, d) = units.first(where: { $0.key >= k }) { _ = i; return d.count }
        guard let d = units.values.first, d.count >= 2 else { return nil }
        return d.count + (Int(d[0]) << 8 | Int(d[1]))
    }
}
