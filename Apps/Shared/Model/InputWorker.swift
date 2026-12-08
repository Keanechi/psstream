import Foundation
import GameController
import Synchronization
import RemotePlayKit

/// The input path, off the main thread (CLAUDE.md, Moonlight-style): GameController delivers pad and
/// keyboard events straight onto `queue`, which reads them, runs `InputPipeline` and hands the result to
/// the ordered network queue. A main-thread stall (SwiftUI, layout) can no longer delay a press.
///
/// Sendable without `@unchecked`: all mutable state sits in one `Mutex`. Everything but `lastInputMs` is
/// only touched on `queue`, so the lock is never contended on the hot path.
final class InputWorker: Sendable {
    /// What the main actor needs to hear, only when it changes.
    enum Update: Sendable {
        case inUse
        case chord(progress: Double, fired: Bool)
    }

    private let queue = DispatchQueue(label: "com.keanechi.psstream.input", qos: .userInteractive)

    private struct State {
        var pipeline = InputPipeline()
        /// The pad whose events count. Events still queued from a dropped pad are ignored.
        var activePad: ObjectIdentifier?
        var touchedAt: Double?
        var lastInputMs: Double = 0
        var chordTimer: (any DispatchSourceTimer)?
        var warnedMainThread = false
    }

    private let state = Mutex(State())
    private let sender: OrderedInputQueue
    private let ui: @Sendable (Update) -> Void

    init(sink: any InputSink, ui: @escaping @Sendable (Update) -> Void) {
        sender = OrderedInputQueue(sink: sink) { pushedAt in
            LatencyProbe.shared.record(.input, ms: (ProcessInfo.processInfo.systemUptime - pushedAt) * 1000)
        }
        self.ui = ui
    }

    var lastInputMs: Double { state.withLock { $0.lastInputMs } }

    // MARK: From the main actor (all hop onto the queue, in order)

    func bind(_ pad: GCExtendedGamepad, of controller: GCController) {
        let id = ObjectIdentifier(pad)
        // Queued before the handler is set, so this pad's first event finds itself active.
        queue.async { [self] in state.withLock { $0.activePad = id } }
        controller.handlerQueue = queue
        pad.valueChangedHandler = { [weak self] pad, _ in self?.padChanged(pad) }
    }

    func bindKeyboard() {
        guard let keyboard = GCKeyboard.coalesced else { return }
        keyboard.handlerQueue = queue
        keyboard.keyboardInput?.keyChangedHandler = { [weak self] input, _, _, _ in
            self?.run { $0.pipeline.update(.keyboard, Self.read(input), at: .now) }
        }
    }

    func controllerDropped(resendNeutral: Bool) {
        queue.async { [self] in
            run { s in
                s.activePad = nil
                return s.pipeline.controllerDropped(resendNeutral: resendNeutral, at: .now)
            }
        }
    }

    func setTouch(_ touch: ControllerState) {
        queue.async { [self] in run { $0.pipeline.update(.touch, touch, at: .now) } }
    }

    func noteTouch(at uptime: Double) {
        queue.async { [self] in state.withLock { $0.touchedAt = uptime } }
    }

    func setKeyboardTyping(_ typing: Bool) {
        queue.async { [self] in run { $0.pipeline.setKeyboardTyping(typing) } }
    }

    func setChord(_ chord: ControllerState.Buttons) {
        queue.async { [self] in state.withLock { $0.pipeline.chord = chord } }
    }

    // MARK: On the queue

    private func padChanged(_ pad: GCExtendedGamepad) {
        let id = ObjectIdentifier(pad)
        let read = Self.read(pad)
        run { s in
            guard s.activePad == id else { return InputPipeline.Output() }
            return s.pipeline.update(.pad, read, at: .now)
        }
    }

    /// One pipeline step: send, time the touch, run the chord timer, tell the UI what changed.
    private func run(_ step: (inout State) -> InputPipeline.Output) {
        let eventAt = ProcessInfo.processInfo.systemUptime
        let onMain = Thread.isMainThread
        let out = state.withLock { s in
            if onMain, !s.warnedMainThread {
                // The lock keeps it correct anyway; this only says the off-main path isn't in effect.
                s.warnedMainThread = true
                print("[psstream] input event on the main thread (handlerQueue not honoured)")
            }
            let out = step(&s)
            if out.send != nil, let touchedAt = s.touchedAt {
                s.lastInputMs = (ProcessInfo.processInfo.systemUptime - touchedAt) * 1000
                s.touchedAt = nil
            }
            if let held = out.chordHeld { setChordTimer(running: held, in: &s) }
            return out
        }
        // One ordered queue: every edge, in order, never tied to the frame tick.
        if let send = out.send { sender.push(send, at: eventAt) }
        if out.becameInUse { ui(.inUse) }
        if let progress = out.chordProgress { ui(.chord(progress: progress, fired: out.chordFired)) }
    }

    /// The pad only reports changes, so while the chord is held still this ticks the ring to 600 ms.
    private func setChordTimer(running: Bool, in s: inout State) {
        guard running != (s.chordTimer != nil) else { return }
        if running {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .milliseconds(16), repeating: .milliseconds(16))
            timer.setEventHandler { [weak self] in self?.run { $0.pipeline.tickChord(at: .now) } }
            timer.resume()
            s.chordTimer = timer
        } else {
            s.chordTimer?.cancel()
            s.chordTimer = nil
        }
    }

    // MARK: Reading devices

    private static func read(_ pad: GCExtendedGamepad) -> ControllerState {
        var s = ControllerState()
        var b: ControllerState.Buttons = []
        // Apple names the face buttons by Xbox letters; we keep positions only.
        if pad.buttonY.isPressed { b.insert(.faceTop) }
        if pad.buttonB.isPressed { b.insert(.faceRight) }
        if pad.buttonA.isPressed { b.insert(.faceBottom) }
        if pad.buttonX.isPressed { b.insert(.faceLeft) }
        if pad.dpad.up.isPressed { b.insert(.dpadUp) }
        if pad.dpad.right.isPressed { b.insert(.dpadRight) }
        if pad.dpad.down.isPressed { b.insert(.dpadDown) }
        if pad.dpad.left.isPressed { b.insert(.dpadLeft) }
        if pad.leftShoulder.isPressed { b.insert(.l1) }
        if pad.rightShoulder.isPressed { b.insert(.r1) }
        if pad.leftThumbstickButton?.isPressed == true { b.insert(.l3) }
        if pad.rightThumbstickButton?.isPressed == true { b.insert(.r3) }
        if pad.buttonMenu.isPressed { b.insert(.options) }
        if pad.buttonOptions?.isPressed == true { b.insert(.create) }
        if pad.buttonHome?.isPressed == true { b.insert(.home) }
        if let dualSense = pad as? GCDualSenseGamepad, dualSense.touchpadButton.isPressed { b.insert(.touchpad) }
        s.buttons = b
        s.leftStick = [pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value]
        s.rightStick = [pad.rightThumbstick.xAxis.value, pad.rightThumbstick.yAxis.value]
        s.l2 = pad.leftTrigger.value
        s.r2 = pad.rightTrigger.value
        return s
    }

    /// Keyboard → controller (CLAUDE.md, Mac). Arrows d-pad, WASD left stick, IJKL right stick,
    /// Return/Space = bottom, Backspace = right, F = left, T = top, Q/E = L1/R1, Z/C = L2/R2,
    /// Tab = Options, ` = Create, H = Home, P = touchpad click.
    private static func read(_ k: GCKeyboardInput) -> ControllerState {
        func on(_ code: GCKeyCode) -> Bool { k.button(forKeyCode: code)?.isPressed == true }
        var s = ControllerState()
        for (code, button) in keyMap where on(code) { s.buttons.insert(button) }
        s.leftStick = [(on(.keyD) ? 1 : 0) - (on(.keyA) ? 1 : 0), (on(.keyW) ? 1 : 0) - (on(.keyS) ? 1 : 0)]
        s.rightStick = [(on(.keyL) ? 1 : 0) - (on(.keyJ) ? 1 : 0), (on(.keyI) ? 1 : 0) - (on(.keyK) ? 1 : 0)]
        s.l2 = on(.keyZ) ? 1 : 0
        s.r2 = on(.keyC) ? 1 : 0
        return s
    }

    private static let keyMap: [(GCKeyCode, ControllerState.Buttons)] = [
        (.upArrow, .dpadUp), (.downArrow, .dpadDown), (.leftArrow, .dpadLeft), (.rightArrow, .dpadRight),
        (.returnOrEnter, .faceBottom), (.spacebar, .faceBottom), (.deleteOrBackspace, .faceRight),
        (.keyF, .faceLeft), (.keyT, .faceTop), (.keyQ, .l1), (.keyE, .r1),
        (.tab, .options), (.graveAccentAndTilde, .create), (.keyH, .home), (.keyP, .touchpad),
    ]
}
