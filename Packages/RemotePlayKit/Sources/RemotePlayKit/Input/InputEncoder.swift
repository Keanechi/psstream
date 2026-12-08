import Foundation

/// ControllerState → input-state payload and input-history events. Spec: clean-room input.md 2-3 (S-011).
/// Face buttons are positional: bottom/right/left/top = the console's 0x88/0x89/0x8A/0x8B.
public struct InputEncoder: Sendable {
    /// One history event and its sequence number.
    public struct Event: Sendable, Equatable {
        public var sequence: UInt16
        public var bytes: [UInt8]
    }

    private var last = ControllerState()
    private var nextSequence: UInt16 = 0
    /// Newest first, at most 8 (input.md 3.3).
    public private(set) var recent: [Event] = []

    public init() {}

    // Button codes, input.md 3.1.
    static let stateButtons: [(ControllerState.Buttons, UInt8)] = [
        (.dpadUp, 0x80), (.dpadDown, 0x81), (.dpadLeft, 0x82), (.dpadRight, 0x83),
        (.l1, 0x84), (.r1, 0x85),
        (.faceBottom, 0x88), (.faceRight, 0x89), (.faceLeft, 0x8A), (.faceTop, 0x8B),
    ]
    /// (button, pressed code, released code).
    static let toggleButtons: [(ControllerState.Buttons, UInt8, UInt8)] = [
        (.options, 0xAC, 0x8C), (.create, 0xAD, 0x8D), (.home, 0xAE, 0x8E),
        (.l3, 0xAF, 0x8F), (.r3, 0xB0, 0x90), (.touchpad, 0xB1, 0x91),
    ]

    /// History events for the change from the last state, in controller order: releases, presses,
    /// then L2 and R2 (touch events would go between; we send none yet). input.md 3.2.
    public mutating func events(for state: ControllerState) -> [Event] {
        let s = state.clamped()
        let released = last.buttons.subtracting(s.buttons)
        let pressed = s.buttons.subtracting(last.buttons)
        var raw: [[UInt8]] = []
        for (button, code) in Self.stateButtons where released.contains(button) { raw.append([0x80, code, 0x00]) }
        for (button, _, up) in Self.toggleButtons where released.contains(button) { raw.append([0x80, up]) }
        for (button, code) in Self.stateButtons where pressed.contains(button) { raw.append([0x80, code, 0xFF]) }
        for (button, down, _) in Self.toggleButtons where pressed.contains(button) { raw.append([0x80, down]) }
        let l2 = Self.trigger(s.l2), r2 = Self.trigger(s.r2)
        if l2 != Self.trigger(last.l2) { raw.append([0x80, 0x86, l2]) }
        if r2 != Self.trigger(last.r2) { raw.append([0x80, 0x87, r2]) }
        last = s
        return raw.map { bytes in
            let event = Event(sequence: nextSequence, bytes: bytes)
            nextSequence &+= 1
            recent.insert(event, at: 0)
            if recent.count > 8 { recent.removeLast() }
            return event
        }
    }

    /// History payload for the newest event: up to 8 most recent, newest first. Header count = events − 1. input.md 1, 3.3.
    public var historyPayload: (sequence: UInt16, countMinusOne: UInt8, bytes: [UInt8])? {
        guard let newest = recent.first else { return nil }
        return (newest.sequence, UInt8(recent.count - 1), recent.flatMap(\.bytes))
    }

    /// 28-byte input state with sticks from `state`; motion idle. input.md 2.
    public static func statePayload(_ state: ControllerState) -> [UInt8] {
        let s = state.clamped()
        var payload = Takion.idleInputState
        // Sticks: big-endian signed 16, up is negative Y. input.md 2.1.
        let sticks = [s.leftStick.x, -s.leftStick.y, s.rightStick.x, -s.rightStick.y].flatMap { be(UInt16(bitPattern: stick($0))) }
        payload.replaceSubrange(17..<25, with: sticks)
        return payload
    }

    static func stick(_ v: Float) -> Int16 { Int16(clamping: Int((v * 32767).rounded())) }
    static func trigger(_ v: Float) -> UInt8 { UInt8(clamping: Int((v * 255).rounded())) }
}
