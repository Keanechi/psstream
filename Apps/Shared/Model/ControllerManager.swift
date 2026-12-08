import Foundation
import Observation
import GameController
import CoreHaptics
import RemotePlayKit

/// Game controllers, keyboard and touch controls feed one `ControllerState`, which is merged, filtered
/// and sent on `InputWorker`'s own queue, never on the main thread (CLAUDE.md streaming principles).
/// This class keeps only what the UI shows, and hears about it only when it changes.
@MainActor
@Observable
final class ControllerManager {
    private(set) var controllerName: String?
    var isControllerConnected: Bool { controllerName != nil }
    /// True once a connected controller has actually sent a press or stick movement. Touch controls key off
    /// this, not "connected": the simulator (and possibly some phones) report a phantom "Gamepad" nobody holds.
    private(set) var isControllerInUse = false

    /// 0...1 while the menu chord is held, for the ring in the stream view.
    private(set) var chordProgress: Double = 0
    /// Increments every time the chord fires. Views watch it with `onChange`.
    private(set) var chordCount = 0
    /// The latest connect / disconnect, so the stream view can show a toast.
    private(set) var lastConnectionEvent: ConnectionEvent?

    var hapticsEnabled = true
    /// "Pause input when controller drops": hold neutral input until any controller reconnects.
    var pauseOnDrop = true
    /// True between a controller dropping and the next one connecting (with `pauseOnDrop`).
    private(set) var inputPaused = false
    var chord: ControllerState.Buttons = [.options, .create] {
        didSet { worker.setChord(chord) }
    }
    /// True while the player types into the console's text field: keys go to the text, not the pad.
    var keyboardTyping = false {
        didSet { worker.setKeyboardTyping(keyboardTyping) }
    }

    struct ConnectionEvent: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let connected: Bool
    }

    private let sink: any InputSink
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private weak var current: GCController?
    @ObservationIgnored private var hapticEngine: CHHapticEngine?

    @ObservationIgnored private lazy var worker = InputWorker(sink: sink) { [weak self] update in
        // Serial main queue, so updates arrive in the order the input queue made them.
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.apply(update) } }
    }

    /// Touch-down → state handed to the network queue, last press. Read by the stats overlay at its own 2 Hz,
    /// so it never re-renders anything per input.
    var lastInputMs: Double { worker.lastInputMs }

    init(sink: any InputSink = CountingInputSink()) {
        self.sink = sink
    }

    /// A new stream starts with input live again.
    func clearInputPause() { inputPaused = false }

    /// Called at touch-down (UIKit time) by the on-screen buttons, for the Input latency stat.
    func noteTouch(at uptime: Double) { worker.noteTouch(at: uptime) }

    func setTouchState(_ s: ControllerState) { worker.setTouch(s) }

    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // Connects and disconnects are rare, so they stay on main; the per-event reads don't.
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            nonisolated(unsafe) let controller = note.object as? GCController
            MainActor.assumeIsolated { self?.attach(controller, announce: true) }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            nonisolated(unsafe) let controller = note.object as? GCController
            MainActor.assumeIsolated { self?.detach(controller) }
        })
        if let existing = GCController.current ?? GCController.controllers().first {
            attach(existing, announce: false)
        }
        observers.append(
            center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.worker.bindKeyboard() }
            })
        worker.bindKeyboard()
    }

    private func apply(_ update: InputWorker.Update) {
        switch update {
        case .inUse:
            // A late event from a pad that just dropped must not mark the next session as "in use".
            if controllerName != nil { isControllerInUse = true }
        case .chord(let progress, let fired):
            chordProgress = progress
            if fired { chordCount += 1 }
        }
    }

    // MARK: Controllers

    private func attach(_ controller: GCController?, announce: Bool) {
        guard let controller, let pad = controller.extendedGamepad else { return }
        current = controller
        let name = controller.vendorName ?? "Controller"
        controllerName = name
        worker.bind(pad, of: controller)
        hapticEngine = nil
        inputPaused = false
        if announce { lastConnectionEvent = ConnectionEvent(name: name, connected: true) }
    }

    private func detach(_ controller: GCController?) {
        guard let controller, controller == current else { return }
        let name = controllerName ?? "Controller"
        current = nil
        controllerName = nil
        isControllerInUse = false
        hapticEngine = nil
        if pauseOnDrop { inputPaused = true }
        worker.controllerDropped(resendNeutral: pauseOnDrop)
        lastConnectionEvent = ConnectionEvent(name: name, connected: false)
        // Another controller may still be connected.
        if let other = GCController.controllers().first(where: { $0 != controller }) {
            attach(other, announce: true)
        }
    }

    // MARK: Feedback from the console (input.md 5)

    /// Rumble (strongest motor drives the intensity) and light bar colour on a physical controller.
    func apply(_ feedback: ControllerFeedback) {
        switch feedback {
        case .rumble(let left, let right):
            let level = Float(max(left, right)) / 255
            // The console resends while it wants rumble; short pulses chain into continuous rumble.
            if level > 0.02 { rumble(intensity: level, duration: 0.12) }
        case .padInfo(let r, let g, let b, _):
            current?.light?.color = GCColor(red: Float(r) / 255, green: Float(g) / 255, blue: Float(b) / 255)
        case .triggers(let left, let right):
            guard adaptiveTriggersEnabled, let pad = current?.extendedGamepad as? GCDualSenseGamepad else { return }
            apply(left, to: pad.leftTrigger)
            apply(right, to: pad.rightTrigger)
        }
    }

    // MARK: Adaptive triggers (S-019 3)

    /// The "Adaptive triggers" setting. Turning it off clears both triggers.
    var adaptiveTriggersEnabled = true {
        didSet { if !adaptiveTriggersEnabled { clearTriggers() } }
    }
    @ObservationIgnored private var loggedUnmapped: Set<UInt8> = []

    /// S-020 T-AT1 mapping. All OS versions we target (26+) have the per-position variants.
    private func apply(_ effect: TriggerEffect, to trigger: GCDualSenseAdaptiveTrigger) {
        switch effect.mode {
        case .off:
            trigger.setModeOff()
        case .feedback(let strengths):
            var s = GCDualSenseAdaptiveTrigger.PositionalResistiveStrengths()
            Self.fill(&s.values, strengths)
            trigger.setModeFeedback(resistiveStrengths: s)
        case .weapon(let start, let end, let strength):
            trigger.setModeWeaponWithStartPosition(start, endPosition: end, resistiveStrength: strength)
        case .vibration(let amplitudes, let frequency):
            var a = GCDualSenseAdaptiveTrigger.PositionalAmplitudes()
            Self.fill(&a.values, amplitudes)
            trigger.setModeVibration(amplitudes: a, frequency: frequency)
        case .unmapped(let type):
            // GameController can't express it (no raw HID access): leave the trigger free, log once per type.
            if loggedUnmapped.insert(type).inserted { print("[psstream] trigger effect 0x\(String(type, radix: 16)) not supported, left off") }
            trigger.setModeOff()
        }
    }

    /// Copies up to 10 values into GameController's fixed-size C array (imported as a tuple of Floats).
    private static func fill<T>(_ tuple: inout T, _ values: [Float]) {
        withUnsafeMutableBytes(of: &tuple) { raw in
            let floats = raw.bindMemory(to: Float.self)
            for i in 0..<min(floats.count, values.count) { floats[i] = values[i] }
        }
    }

    /// Session end or background: no effect may stay on the controller. No-op without a DualSense.
    func clearTriggers() {
        guard let pad = current?.extendedGamepad as? GCDualSenseGamepad else { return }
        pad.leftTrigger.setModeOff()
        pad.rightTrigger.setModeOff()
    }

    // MARK: Rumble

    /// Basic rumble (UX_SPEC §7, M5). Intensity 0...1. Silently does nothing without a controller,
    /// without haptics support, or when the user turned haptics off.
    func rumble(intensity: Float = 0.8, duration: TimeInterval = 0.25) {
        guard hapticsEnabled, let controller = current else { return }
        do {
            if hapticEngine == nil {
                guard let engine = controller.haptics?.createEngine(withLocality: .default) else { return }
                try engine.start()
                hapticEngine = engine
            }
            guard let engine = hapticEngine else { return }
            let event = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity)],
                relativeTime: 0,
                duration: duration
            )
            let player = try engine.makePlayer(with: CHHapticPattern(events: [event], parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            hapticEngine = nil
        }
    }
}
