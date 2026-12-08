import Foundation
import Observation
import RemotePlayKit

/// One connect-then-stream attempt. M0 fakes the steps; M4 replaces `run()` with the real session.
@MainActor
@Observable
final class StreamSession: Identifiable {
    enum Phase: Equatable {
        case connecting(ConnectStep)
        case streaming
        /// Connection dropped mid-stream. Last frame stays up, dimmed, for up to 10 s (UX_SPEC §3.6).
        case reconnecting
        case failed(title: String, detail: String)
    }

    /// Streaming or trying to get back: both keep the video view on screen.
    var isOnVideo: Bool { phase == .streaming || phase == .reconnecting }

    /// How long we retry silently before showing the error. UX_SPEC §3.6.
    static let reconnectWindow: Duration = .seconds(10)

    let id = UUID()
    let console: Console
    let steps: [ConnectStep]
    private(set) var phase: Phase
    private(set) var startedStreamingAt: Date?

    var scaling: ScalingMode
    var statsMode: StreamSettings.StatsOverlay
    /// Wakes the console and waits until it answers awake (AppModel). Set for one-tap Play on a resting console.
    var wakeFirst: (@MainActor () async -> Bool)?
    /// Network type and an optional warning, shown on the connect screen (Network check setting).
    var networkTitle: String?
    var networkWarning: String?
    /// Dynamic bitrate: watch loss and offer "Lower quality" (nil when the setting is off).
    var lossMonitor: LossMonitor?
    /// Set when loss stayed high; the stream view offers a one-tap lower quality.
    var lowerQualitySuggested = 0
    /// Away mode (small packets for a VPN) is on for this connection. Shown as a badge.
    var awayMode = false
    /// This console's touch controls arrangement, and whether the player is editing it.
    var touchLayout = TouchLayout()
    var editingTouchLayout = false
    /// Frame loss in the last second, 0...100.
    private(set) var lossPercent: Double = 0
    var showTouchControls = false
    /// Set when the "Ask" setting wants a one-time offer of touch controls (UX_SPEC §3.7).
    var offerTouchControls = false

    private var task: Task<Void, Never>?
    /// The real session's start (init, retries while the console releases, ctrl, stream). Cancelled with us.
    private var startTask: Task<Void, Never>?
    /// Pairing keys. With them the session is real (RemotePlaySession); without, the M0 fake runs.
    var secrets: RegistrationResult?
    var launch = LaunchSpec()
    /// Live transport numbers while a real session runs.
    private(set) var live: RemotePlaySession.Stats?
    private var remote: RemotePlaySession?
    /// Hands frames from the session (its actor) to the view's decoder (its queue).
    let frames = FrameRelay()
    var inputRouter: InputRouter?
    let audio: AudioPlayer
    /// Microphone setting for this session; the stream menu mutes and unmutes it.
    let microphoneEnabled: Bool
    private(set) var micMuted = false
    private let mic = MicrophoneCapture()
    private var micSend: Task<Void, Never>?
    /// The console's text field while it's open (S-019 5), nil when closed.
    private(set) var keyboardText: String?
    /// Counts console "opened" messages, so a re-open starts a fresh field.
    private(set) var keyboardOpens = 0
    /// Keyboard messages go out one after another, in edit order.
    private var keyboardSend: Task<Void, Never>?
    /// Texts we sent lately: a 0x0024 carrying one of them is an echo, not a console edit, so a late echo
    /// can't roll back what the player has typed since.
    private var keyboardSent: [String] = []
    /// Shown under the connect steps while the console still holds the previous session.
    private(set) var waitingNote: String?
    /// Set by AppModel when the last session ended without a clean teardown (app killed mid-stream).
    var previousSessionUnclean = false
    /// The real session failed or the console ended it: nothing is left open, so the next start needn't wait.
    var onRemoteClosed: @MainActor () -> Void = {}
    /// Rumble and light bar for a physical controller (set by AppModel).
    var onFeedback: @MainActor (ControllerFeedback) -> Void = { _ in }
    /// Debug only: holds each connect step for a minute so it can be screenshotted.
    private let slowForReview: Bool

    init(
        console: Console, scaling: ScalingMode, statsMode: StreamSettings.StatsOverlay = .compact, slowForReview: Bool = false,
        microphone: Bool = false
    ) {
        self.microphoneEnabled = microphone
        self.audio = AudioPlayer(recording: microphone)
        self.statsMode = statsMode
        self.slowForReview = slowForReview
        self.console = console
        self.steps = console.connectSteps
        self.scaling = scaling
        self.phase = .connecting(console.connectSteps[0])
    }

    func isDone(_ step: ConnectStep) -> Bool {
        switch phase {
        case .streaming, .reconnecting: return true
        case .failed: return false
        case .connecting(let current):
            guard let a = steps.firstIndex(of: step), let b = steps.firstIndex(of: current) else { return false }
            return a < b
        }
    }

    func start() {
        task?.cancel()
        phase = .connecting(steps[0])
        task = Task { [weak self] in await self?.run() }
    }

    /// `restConsole`: also put the PS5 into rest mode (the "Rest PS5 when I finish" setting or the menu action).
    func cancel(restConsole: Bool = false) {
        task?.cancel()
        task = nil
        startTask?.cancel()
        startTask = nil
        audio.stop()
        mic.stop()
        if let remote { Task { [inputRouter] in await inputRouter?.setTarget(nil); await remote.stop(restConsole: restConsole) } }
        remote = nil
    }

    private func run() async {
        if let wakeFirst, steps.contains(.waking) {
            phase = .connecting(.waking)
            guard await wakeFirst() else {
                if Task.isCancelled { return }
                phase = .failed(
                    title: "\(console.name) didn't wake up",
                    detail: "Check Settings › System › Power Saving › Features Available in Rest Mode on the console."
                )
                return
            }
            if Task.isCancelled { return }
        }
        if let secrets { return await runReal(secrets) }
        for step in steps {
            phase = .connecting(step)
            // A resting console takes longer to wake. Kept short so M0 is quick to click through.
            let delay: Duration = slowForReview ? .seconds(60) : (step == .waking ? .seconds(1.6) : .seconds(0.7))
            do { try await Task.sleep(for: delay) } catch { return }

            // M0 test hook: addresses in TEST-NET-1 (192.0.2.0/24, RFC 5737) always fail,
            // so the error state can be checked. See docs/protocol/SOURCES.md S-002.
            if step == .connecting, console.address.value.hasPrefix("192.0.2.") {
                phase = .failed(
                    title: "Couldn't reach \(console.name)",
                    detail: "Check it's on and connected to the network, then try again."
                )
                return
            }
        }
        startedStreamingAt = Date()
        phase = .streaming
    }

    /// Real session: phases map onto the connect steps; ending or failing shows the error state.
    private func runReal(_ secrets: RegistrationResult) async {
        let session = RemotePlaySession(
            host: console.address.value, registKey: secrets.registKey, rpKey: secrets.rpKey,
            launch: launch, log: { print("[psstream] \($0)") },
            onFrame: { [frames] in frames.send($0, arrived: $1) },
            onAudio: { [audio, frames] in if !frames.paused { audio.play($0, $1) } },
            onFeedback: { [onFeedback] f in Task { @MainActor in onFeedback(f) } },
            onKeyboard: { [weak self] e in Task { @MainActor in self?.keyboardEvent(e) } })
        remote = session
        frames.onNeedKeyframe = { [weak session] in Task { await session?.requestKeyframe() } }
        let router = inputRouter
        let wait = previousSessionUnclean
        if wait { waitingNote = RemotePlaySession.waitingForRelease }
        startTask?.cancel()
        startTask = Task {
            await router?.setTarget(session)
            // The app was killed mid-stream last time: give the console a moment before the first try.
            if wait { try? await Task.sleep(for: .seconds(2)) }
            guard !Task.isCancelled else { return }
            await session.start()
        }
        for await update in session.updates {
            live = update.stats
            frames.rttMs = update.stats.rttMs
            if var monitor = lossMonitor {
                if monitor.sample(framesLost: update.stats.framesLost, framesAssembled: update.stats.framesAssembled), !frames.paused {
                    lowerQualitySuggested += 1
                }
                lossPercent = monitor.lossRate * 100
                lossMonitor = monitor
            }
            switch update.phase {
            case .connecting(let step):
                waitingNote = step == RemotePlaySession.waitingForRelease ? step : nil
                phase = .connecting(step == "Starting stream" ? .startingStream : .connecting)
            case .streaming:
                if phase != .streaming {
                    if startedStreamingAt == nil { updateMic() }
                    startedStreamingAt = Date()
                    phase = .streaming
                }
            case .failed(let reason):
                phase = .failed(title: "Couldn't start the stream", detail: reason)
                stopMedia()
                onRemoteClosed()
            case .ended(let reason):
                phase = .failed(title: "Session ended", detail: reason)
                stopMedia()
                onRemoteClosed()
            }
            print("[psstream] phase \(update.phase) video \(update.stats.videoPackets) audio \(update.stats.audioPackets) kbps \(update.stats.bitrateKbps) macFail \(update.stats.macFailures)")
        }
    }

    // MARK: Background grace (AppModel decides how long)

    /// In the background: stop decoding and playing, but keep the session (heartbeats, acks, idle input).
    /// Back in the foreground: ask for a keyframe, since frames were dropped meanwhile.
    func setBackgrounded(_ backgrounded: Bool) {
        frames.paused = backgrounded
        if backgrounded {
            audio.stop()
            mic.stop()
        } else if let remote {
            Task { await remote.requestKeyframe() }
            // Only a live stream gets the mic back: not while connecting, not on the error screen.
            if !micMuted, isOnVideo { updateMic() }
        }
    }

    // MARK: Keyboard (S-019 5)

    private func keyboardEvent(_ event: RemotePlaySession.KeyboardEvent) {
        switch event {
        case .opened(let text):
            keyboardText = text
            keyboardOpens += 1
            keyboardSent = []
        case .changed(let text):
            guard keyboardText != nil, !keyboardSent.contains(text) else { return }
            keyboardText = text
        case .closed: keyboardText = nil
        }
    }

    /// Each edit sends the whole field.
    func keyboardEdited(_ text: String) {
        guard keyboardText != nil, text != keyboardText else { return }
        keyboardText = text
        keyboardSent = Array((keyboardSent + [text]).suffix(16))
        sendKeyboard { await $0.setKeyboardText(text) }
    }

    /// Done accepts, Cancel rejects; either closes our field.
    func finishKeyboard(accept: Bool) {
        guard keyboardText != nil else { return }
        keyboardText = nil
        sendKeyboard { await $0.closeKeyboard(accept: accept) }
    }

    private func sendKeyboard(_ send: @escaping @Sendable (RemotePlaySession) async -> Void) {
        guard let remote else { return }
        let previous = keyboardSend
        keyboardSend = Task {
            await previous?.value
            await send(remote)
        }
    }

    // MARK: Microphone (S-019 4)

    /// Stream menu toggle. Muted also stops capturing, so the system's mic indicator goes off.
    func setMicMuted(_ muted: Bool) {
        micMuted = muted
        updateMic()
    }

    /// The console ended or the start failed: nothing may keep playing or listening.
    private func stopMedia() {
        audio.stop()
        mic.stop()
    }

    /// Tells the console (connect once, then mute/unmute) and starts or stops capture to match.
    /// Mute messages go out one after another, so the console ends in the state the switch shows.
    private func updateMic() {
        guard microphoneEnabled, let remote else { return }
        let muted = micMuted
        let previous = micSend
        micSend = Task {
            await previous?.value
            await remote.setMicMuted(muted)
        }
        if muted {
            mic.stop()
        } else {
            mic.start { frame in remote.sendMicFrame(frame) }
        }
    }

    // MARK: Connection loss

    /// Called by the transport when packets stop (M4). Until then, the debug menu calls it.
    /// `recovers` decides whether the fake transport comes back in time.
    func connectionLost(recovers: Bool) {
        guard phase == .streaming else { return }
        task?.cancel()
        phase = .reconnecting
        task = Task { [weak self] in
            let wait: Duration = recovers ? .seconds(3) : StreamSession.reconnectWindow
            do { try await Task.sleep(for: wait) } catch { return }
            guard let self, self.phase == .reconnecting else { return }
            if recovers {
                self.phase = .streaming
            } else {
                self.phase = .failed(
                    title: "Connection lost",
                    detail: "We couldn't get back to \(self.console.name). Check your network, then reconnect."
                )
            }
        }
    }
}

/// Thread-safe hand-off of Annex B frames, plus the latest RTT for the stats overlay.
final class FrameRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var _target: (@Sendable ([UInt8], Double, Double) -> Void)?
    private var _rtt: Double = 0
    private var _paused = false
    /// True while the app is in the background: frames (and audio) are dropped, not decoded.
    var paused: Bool {
        get { lock.withLock { _paused } }
        set { lock.withLock { _paused = newValue } }
    }
    /// (frame, first-packet uptime, reassembly-done uptime).
    var target: (@Sendable ([UInt8], Double, Double) -> Void)? {
        get { lock.withLock { _target } }
        set { lock.withLock { _target = newValue } }
    }
    var rttMs: Double {
        get { lock.withLock { _rtt } }
        set { lock.withLock { _rtt = newValue } }
    }
    private var _onNeedKeyframe: (@Sendable () -> Void)?
    private var lastKeyframeAsk: Double = -1
    /// Asks the console for a fresh keyframe (set by the session).
    var onNeedKeyframe: (@Sendable () -> Void)? {
        get { lock.withLock { _onNeedKeyframe } }
        set { lock.withLock { _onNeedKeyframe = newValue } }
    }
    func send(_ frame: [UInt8], arrived: Double) {
        guard !paused else { return }
        target?(frame, arrived, ProcessInfo.processInfo.systemUptime)
    }
    /// The decoder can't continue (no parameter sets yet, or a lost reference): ask for a keyframe,
    /// at most every 0.5 s. Without this a missed first keyframe leaves the screen black, because the
    /// console only sends one at the start and on request.
    func needKeyframe() {
        let now = ProcessInfo.processInfo.systemUptime
        let ask: (@Sendable () -> Void)? = lock.withLock {
            // No handler yet: nothing gets sent, so don't use up the throttle window either.
            guard _onNeedKeyframe != nil, lastKeyframeAsk < 0 || now - lastKeyframeAsk >= 0.5 else { return nil }
            lastKeyframeAsk = now
            return _onNeedKeyframe
        }
        ask?()
    }
}
