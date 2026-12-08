import Foundation

/// A snapshot of the player's controls, independent of where they came from
/// (GameController, touch controls, keyboard). The wire encoding is unknown until
/// captures (docs/protocol I1–I2); this type is what the encoder will read.
public struct ControllerState: Sendable, Equatable {
    public struct Buttons: OptionSet, Sendable, Hashable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }

        // Positional names: the face buttons are top/right/bottom/left so the UI never
        // draws PlayStation shapes (CLAUDE.md, No Sony branding).
        public static let faceTop = Buttons(rawValue: 1 << 0)
        public static let faceRight = Buttons(rawValue: 1 << 1)
        public static let faceBottom = Buttons(rawValue: 1 << 2)
        public static let faceLeft = Buttons(rawValue: 1 << 3)
        public static let dpadUp = Buttons(rawValue: 1 << 4)
        public static let dpadRight = Buttons(rawValue: 1 << 5)
        public static let dpadDown = Buttons(rawValue: 1 << 6)
        public static let dpadLeft = Buttons(rawValue: 1 << 7)
        public static let l1 = Buttons(rawValue: 1 << 8)
        public static let r1 = Buttons(rawValue: 1 << 9)
        public static let l3 = Buttons(rawValue: 1 << 10)
        public static let r3 = Buttons(rawValue: 1 << 11)
        public static let options = Buttons(rawValue: 1 << 12)
        public static let create = Buttons(rawValue: 1 << 13)
        public static let home = Buttons(rawValue: 1 << 14)
        public static let touchpad = Buttons(rawValue: 1 << 15)
    }

    public var buttons: Buttons = []
    /// -1 ... 1, +y is up.
    public var leftStick: SIMD2<Float> = .zero
    public var rightStick: SIMD2<Float> = .zero
    /// 0 ... 1.
    public var l2: Float = 0
    public var r2: Float = 0

    public init() {}

    /// Clamps every analog value into range. Call before sending.
    public func clamped() -> ControllerState {
        var s = self
        s.leftStick = Self.clampStick(leftStick)
        s.rightStick = Self.clampStick(rightStick)
        s.l2 = min(max(l2, 0), 1)
        s.r2 = min(max(r2, 0), 1)
        return s
    }

    private static func clampStick(_ v: SIMD2<Float>) -> SIMD2<Float> {
        let length = (v.x * v.x + v.y * v.y).squareRoot()
        guard length > 1 else { return v }
        return v / length
    }
}

/// Decides when a new state is worth sending: on any button change immediately, and on analog
/// changes only past a small dead-band, so a resting thumb doesn't flood the link
/// (CLAUDE.md: "Send input on change, off the main thread").
public struct InputChangeFilter: Sendable {
    public var analogThreshold: Float
    private var last: ControllerState?

    public init(analogThreshold: Float = 0.01) {
        self.analogThreshold = analogThreshold
    }

    /// Returns true if `state` should be sent, and remembers it if so.
    public mutating func shouldSend(_ state: ControllerState) -> Bool {
        guard let last else {
            self.last = state
            return true
        }
        let changed = state.buttons != last.buttons
            || Self.moved(state.leftStick, last.leftStick, analogThreshold)
            || Self.moved(state.rightStick, last.rightStick, analogThreshold)
            || abs(state.l2 - last.l2) > analogThreshold
            || abs(state.r2 - last.r2) > analogThreshold
            // Always send a return to rest exactly, so nothing stays slightly held.
            || (state.leftStick == .zero && last.leftStick != .zero)
            || (state.rightStick == .zero && last.rightStick != .zero)
            || (state.l2 == 0 && last.l2 != 0)
            || (state.r2 == 0 && last.r2 != 0)
        if changed { self.last = state }
        return changed
    }

    private static func moved(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ t: Float) -> Bool {
        abs(a.x - b.x) > t || abs(a.y - b.y) > t
    }
}

/// Recognises the "open stream menu" chord: the configured buttons held together for 0.6 s
/// (UX_SPEC §3.6). Pure logic with injected time so it can be tested.
public struct MenuChordDetector: Sendable {
    public static let holdDuration: Duration = .milliseconds(600)

    public var chord: ControllerState.Buttons
    private var heldSince: ContinuousClock.Instant?
    private var fired = false

    public init(chord: ControllerState.Buttons = [.options, .create]) {
        self.chord = chord
    }

    public enum Event: Equatable, Sendable {
        case none
        /// Chord is held; `progress` 0...1 drives the ring around the menu icon.
        case holding(progress: Double)
        /// Fires once per hold.
        case triggered
        /// Released before it fired.
        case cancelled
    }

    public mutating func update(buttons: ControllerState.Buttons, at now: ContinuousClock.Instant) -> Event {
        let held = buttons.isSuperset(of: chord)
        guard held else {
            let wasHolding = heldSince != nil && !fired
            heldSince = nil
            fired = false
            return wasHolding ? .cancelled : .none
        }
        if fired { return .none }
        let start = heldSince ?? now
        heldSince = start
        let elapsed = start.duration(to: now)
        if elapsed >= Self.holdDuration {
            fired = true
            return .triggered
        }
        return .holding(progress: elapsed / Self.holdDuration)
    }
}

/// Where controller input goes. The real implementation encodes and sends to the console (M4/M5,
/// after captures). Until then the app uses `CountingInputSink` so input can be checked in the UI.
public protocol InputSink: Sendable {
    func send(_ state: ControllerState) async
}

public actor CountingInputSink: InputSink {
    public private(set) var sent = 0
    public private(set) var lastState = ControllerState()
    public init() {}
    public func send(_ state: ControllerState) {
        sent += 1
        lastState = state
    }
}

/// Forwards input to whichever session is live (or nowhere). The app's ControllerManager keeps one sink for
/// its lifetime; sessions come and go.
public actor InputRouter: InputSink {
    private var target: (any InputSink)?
    public init() {}
    public func setTarget(_ target: (any InputSink)?) { self.target = target }
    public func send(_ state: ControllerState) async { await target?.send(state) }
}

/// Sends states to a sink strictly in the order they were pushed (one consumer). A Task per state
/// doesn't keep order, so a fast press and release could arrive swapped.
public final class OrderedInputQueue: Sendable {
    private let continuation: AsyncStream<(ControllerState, Double)>.Continuation
    private let task: Task<Void, Never>

    /// `sent` gets each state's push time once the sink has sent it (input latency).
    public init(sink: any InputSink, sent: (@Sendable (Double) -> Void)? = nil) {
        let (stream, continuation) = AsyncStream.makeStream(of: (ControllerState, Double).self, bufferingPolicy: .unbounded)
        self.continuation = continuation
        task = Task.detached(priority: .userInitiated) {
            for await (state, pushedAt) in stream {
                await sink.send(state)
                sent?(pushedAt)
            }
        }
    }

    /// `at`: when the event happened, in system uptime seconds.
    public func push(_ state: ControllerState, at time: Double = ProcessInfo.processInfo.systemUptime) {
        continuation.yield((state, time))
    }

    deinit { continuation.finish(); task.cancel() }
}
