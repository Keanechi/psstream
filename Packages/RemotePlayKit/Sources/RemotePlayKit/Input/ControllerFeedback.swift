import Foundation

/// Feedback the console sends for the controller, as DATA chunks. Spec: clean-room input.md 5 (S-011).
public enum ControllerFeedback: Sendable, Equatable {
    /// Motors 0...255: left (strong), right (weak). Data type 7.
    case rumble(left: UInt8, right: UInt8)
    /// Light bar colour and player LED index. Data type 9 (17- or 25-byte form).
    case padInfo(red: UInt8, green: UInt8, blue: UInt8, playerIndex: UInt8)
    /// DualSense adaptive trigger effects. Data type 11 (S-011 input.md 5.2, S-019 3).
    case triggers(left: TriggerEffect, right: TriggerEffect)

    /// Nil for data types we don't use or short payloads.
    public static func parse(dataType: UInt8, _ d: [UInt8]) -> ControllerFeedback? {
        switch dataType {
        case 7 where d.count >= 3:
            return .rumble(left: d[1], right: d[2])
        case 9 where d.count >= 25:
            return .padInfo(red: d[9], green: d[10], blue: d[11], playerIndex: d[8])
        case 11 where d.count >= 25:
            let left = TriggerEffect(type: d[1], parameters: Array(d[5..<15]))
            return .triggers(left: left, right: TriggerEffect(type: d[2], parameters: Array(d[15..<25])))
        case 9 where d.count >= 17:
            return .padInfo(red: d[1], green: d[2], blue: d[3], playerIndex: d[0])
        default:
            return nil
        }
    }
}

/// One trigger's effect in the controller's own raw form: a type byte and 10 parameter bytes, exactly as the
/// DualSense HID output report carries them (S-019 3). Decoding: S-020 T-AT1.
public struct TriggerEffect: Sendable, Equatable {
    public var type: UInt8
    public var parameters: [UInt8]

    /// What the effect means for GameController's adaptive trigger API. Positions and strengths are 0...1:
    /// trigger position i of 0...9 is i/9, strength k of 1...8 is k/8 (S-020 T-AT1).
    public enum Mode: Sendable, Equatable {
        case off
        /// Resistance per position (10 values, 0 = none).
        case feedback(strengths: [Float])
        /// Resistance between two positions that gives way, like a trigger break.
        case weapon(start: Float, end: Float, strength: Float)
        /// Vibration amplitude per position (10 values) at a frequency 0...1.
        case vibration(amplitudes: [Float], frequency: Float)
        /// A type GameController can't express, or a malformed block. The trigger stays off.
        case unmapped(UInt8)
    }

    /// Type 0x05 with zero parameters is what the reference client writes to clear a trigger (S-019 3).
    public static let clearType: UInt8 = 0x05
    public static let off = TriggerEffect(type: clearType, parameters: [UInt8](repeating: 0, count: 10))
    /// Zone types (S-020 T-AT1).
    static let feedbackType: UInt8 = 0x21, weaponType: UInt8 = 0x25, vibrationType: UInt8 = 0x26
    /// Older "simple" continuous resistance: P0 start, P1 force, both on a 0...255 scale (S-020, uncertain).
    static let simpleFeedbackType: UInt8 = 0x01

    public var mode: Mode {
        guard type != Self.clearType else { return .off }
        guard parameters.count >= 10 else { return .unmapped(type) }
        let p = parameters
        // P0..P1: 16-bit LE mask of positions 0...9. P2..P5: 32-bit LE, 3 bits per position = value - 1.
        let mask = Int(p[0]) | Int(p[1]) << 8
        let packed = UInt32(p[2]) | UInt32(p[3]) << 8 | UInt32(p[4]) << 16 | UInt32(p[5]) << 24
        let zones: [Float] = (0..<10).map { i in
            mask & (1 << i) == 0 ? 0 : Float((packed >> (3 * UInt32(i))) & 7 + 1) / 8
        }
        switch type {
        case Self.feedbackType:
            return .feedback(strengths: zones)
        case Self.vibrationType:
            return .vibration(amplitudes: zones, frequency: Float(p[8]) / 255)  // P8 Hz; /255 is uncertain (S-020)
        case Self.weaponType:
            // Exactly two bits: start 2...7, end start+1...8.
            let set = (0..<10).filter { mask & (1 << $0) != 0 }
            guard set.count == 2, (2...7).contains(set[0]), set[1] <= 8 else { return .unmapped(type) }
            return .weapon(start: Float(set[0]) / 9, end: Float(set[1]) / 9, strength: Float(p[2] & 7 + 1) / 8)
        case Self.simpleFeedbackType:
            // Best effort (S-020): resistance P1/255 from position P0/255 to the end.
            let start = Float(p[0]) / 255, strength = Float(p[1]) / 255
            return .feedback(strengths: (0..<10).map { Float($0) / 9 >= start ? strength : 0 })
        default:
            return .unmapped(type)
        }
    }
}
