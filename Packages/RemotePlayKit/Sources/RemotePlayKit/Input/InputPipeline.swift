/// Everything input does per event, as pure logic: merge the controller, touch and keyboard states,
/// run the change filter and the menu chord, and say what to send and what the UI should hear.
/// The app runs it on one serial input queue, off the main thread (CLAUDE.md streaming principles).
public struct InputPipeline: Sendable {
    public enum Source: Sendable { case pad, touch, keyboard }

    /// What one event produced. Everything optional is nil when it didn't change.
    public struct Output: Equatable, Sendable {
        /// The merged state to send to the console.
        public var send: ControllerState?
        /// New value for the chord ring (0 when it ends).
        public var chordProgress: Double?
        /// The chord fired: open or close the stream menu.
        public var chordFired = false
        /// True while the chord is held and not fired yet (the chord timer should run), nil if the chord wasn't checked.
        public var chordHeld: Bool?
        /// A controller sent its first real press or stick movement.
        public var becameInUse = false

        public init() {}
    }

    public var chord: ControllerState.Buttons {
        get { detector.chord }
        set { detector.chord = newValue }
    }
    /// True once the connected controller has actually been used (the simulator reports a phantom pad nobody holds).
    public private(set) var controllerInUse = false
    /// True while the player types into the console's text field: keys go to the text, not the pad.
    public private(set) var keyboardTyping = false

    private var pad = ControllerState()
    private var touch = ControllerState()
    private var keyboard = ControllerState()
    private var filter = InputChangeFilter()
    private var detector = MenuChordDetector()
    private var progress: Double = 0

    public init() {}

    public mutating func update(_ source: Source, _ state: ControllerState, at now: ContinuousClock.Instant) -> Output {
        var out = Output()
        switch source {
        case .pad:
            pad = state
            if !controllerInUse, Self.isActive(state) {
                controllerInUse = true
                out.becameInUse = true
            }
            stepChord(at: now, into: &out)
        case .touch:
            touch = state
        case .keyboard:
            guard !keyboardTyping else { return out }
            keyboard = state
        }
        out.send = merged()
        return out
    }

    /// The pad only reports changes, so while the chord is held still the app ticks this to advance the ring.
    public mutating func tickChord(at now: ContinuousClock.Instant) -> Output {
        var out = Output()
        stepChord(at: now, into: &out)
        return out
    }

    public mutating func setKeyboardTyping(_ typing: Bool) -> Output {
        keyboardTyping = typing
        guard typing else { return Output() }
        keyboard = ControllerState()
        var out = Output()
        out.send = merged()
        return out
    }

    /// The controller went away. `resendNeutral` ("pause input on drop") sends the neutral state even if the
    /// filter thinks nothing changed, so nothing stays held on the console.
    public mutating func controllerDropped(resendNeutral: Bool, at now: ContinuousClock.Instant) -> Output {
        pad = ControllerState()
        controllerInUse = false
        if resendNeutral { filter = InputChangeFilter() }
        var out = Output()
        stepChord(at: now, into: &out)
        out.send = merged()
        return out
    }

    /// Pad, then touch, then keyboard: buttons add up, a moved stick wins, triggers take the strongest.
    public static func merge(pad: ControllerState, touch: ControllerState, keyboard: ControllerState) -> ControllerState {
        var merged = pad
        for other in [touch, keyboard] {
            merged.buttons.formUnion(other.buttons)
            if other.leftStick != .zero { merged.leftStick = other.leftStick }
            if other.rightStick != .zero { merged.rightStick = other.rightStick }
            merged.l2 = max(merged.l2, other.l2)
            merged.r2 = max(merged.r2, other.r2)
        }
        return merged.clamped()
    }

    private static func isActive(_ s: ControllerState) -> Bool {
        !s.buttons.isEmpty || s.leftStick != .zero || s.rightStick != .zero || s.l2 > 0.1 || s.r2 > 0.1
    }

    private mutating func merged() -> ControllerState? {
        let out = Self.merge(pad: pad, touch: touch, keyboard: keyboard)
        return filter.shouldSend(out) ? out : nil
    }

    private mutating func stepChord(at now: ContinuousClock.Instant, into out: inout Output) {
        var next: Double = 0
        out.chordHeld = false
        switch detector.update(buttons: pad.buttons, at: now) {
        case .holding(let p):
            next = p
            out.chordHeld = true
        case .triggered:
            out.chordFired = true
        case .cancelled, .none:
            break
        }
        if next != progress || out.chordFired {
            progress = next
            out.chordProgress = next
        }
    }
}
