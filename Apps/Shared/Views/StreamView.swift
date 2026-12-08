import SwiftUI
import RemotePlayKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The stream screen. UX_SPEC §3.6. In M0 the video is a moving test pattern.
struct StreamView: View {
    @Bindable var session: StreamSession
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var menuOpen = false
    @State private var menuAnimation: Animation = Motion.menuTouch
    @State private var grabberVisible = true
    @State private var dragOffset: CGFloat = 0
    @State private var toast: Toast?
    @State private var video = VideoFeed()

    private var controllers: ControllerManager { model.controllers }

    var body: some View {
        GeometryReader { proxy in
            let placement = MenuPlacement(size: proxy.size)
            #if os(iOS)
            // Duo cover screen: video only, one tap opens the menu (no controls or stats over a small picture).
            let cover = StreamLayout.isCoverScreen(proxy.size)
            let touchVisible =
                ((session.showTouchControls && !controllers.isControllerInUse) || session.editingTouchLayout) && !menuOpen && !cover
            #else
            let cover = false
            let touchVisible = false
            #endif
            // Portrait (any device, Duo cover screen, Duo half-fold): video centred in the top half, controls
            // in the bottom half instead of over the picture. Same views in both layouts, so rotating or
            // folding just re-lays them out; the session keeps running.
            let split = touchVisible && proxy.size.height > proxy.size.width
            let videoHeight = split ? proxy.size.height / 2 : proxy.size.height

            ZStack {
                Group {
                    if let live = session.live, video.stats == nil {
                        // Real session before the first decoded frame.
                        ZStack {
                            VideoSurface(feed: video, scaling: session.scaling)
                            LiveSessionPanel(console: session.console.name, stats: live)
                        }
                    } else if video.failed {
                        // VideoToolbox couldn't run (for example an old simulator). Drawn pattern instead.
                        TestPatternView(scaling: session.scaling, paused: session.phase == .reconnecting)
                    } else {
                        VideoSurface(feed: video, scaling: session.scaling)
                    }
                }
                .frame(height: videoHeight)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea(edges: split ? [.horizontal] : .all)
                .accessibilityLabel("Stream video")

                Group {
                    switch cover ? .off : session.statsMode {
                    case .full:
                        StatsOverlay(
                            start: session.startedStreamingAt ?? .now, live: video.stats,
                            lossPercent: session.lossPercent, targetKbps: session.live?.consoleTargetKbps ?? 0
                        )
                        .onTapGesture { session.statsMode = .compact }
                    case .compact:
                        CompactStatsDot(start: session.startedStreamingAt ?? .now, live: video.stats) { session.statsMode = .full }
                    case .off:
                        EmptyView()
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(.opacity)

                if controllers.inputPaused {
                    InputPausedPill()
                        .padding(.bottom, 16)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.opacity)
                }

                #if os(iOS)
                if touchVisible {
                    TouchControlsView(
                        haptics: model.settings.haptics, layout: session.touchLayout, editing: session.editingTouchLayout,
                        onLayoutChange: { model.saveTouchLayout($0, for: session.console) }
                    ) { controllers.setTouchState($0) }
                        .environment(\.buttonPressDelay, model.settings.buttonResponse.delay)
                        .environment(\.touchDown, { controllers.noteTouch(at: $0) })
                        .frame(height: split ? proxy.size.height / 2 : proxy.size.height)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.opacity)
                }
                #endif

                if session.editingTouchLayout && !menuOpen {
                    TouchLayoutEditBar(
                        canReset: !session.touchLayout.isDefault,
                        reset: { model.saveTouchLayout(TouchLayout(), for: session.console) },
                        done: { session.editingTouchLayout = false }
                    )
                    .padding(.top, 8)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .zIndex(1)
                }

                if cover && !menuOpen {
                    // Whole picture is the menu button on the cover screen.
                    Color.black.opacity(0.001)
                        .contentShape(.rect)
                        .onTapGesture { openMenu(byTouch: true) }
                        .accessibilityLabel("Open stream menu")
                        .accessibilityAddTraits(.isButton)
                }

                if session.awayMode && !cover {
                    AwayBadge()
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .allowsHitTesting(false)
                }

                if !session.editingTouchLayout {
                    Grabber(visible: grabberVisible) { openMenu(byTouch: true) }
                        .frame(maxHeight: .infinity, alignment: .top)
                }

                if controllers.chordProgress > 0 {
                    ChordRing(progress: controllers.chordProgress)
                        .padding(.top, 10)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .transition(.opacity)
                }

                ToastHost(toast: $toast)
                    .zIndex(3)

                if let text = session.keyboardText {
                    KeyboardEntryBar(current: text, edited: session.keyboardEdited, finish: session.finishKeyboard)
                        .id(session.keyboardOpens)
                        .padding(12)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .zIndex(4)
                }

                if menuOpen {
                    // Tap outside to close.
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { closeMenu(byTouch: true) }
                        .accessibilityHidden(true)

                    StreamMenu(session: session, video: video, end: { model.endSession() }, close: { closeMenu(byTouch: true) })
                        .frame(width: placement == .trailing ? 300 : nil)
                        .frame(maxWidth: placement == .top ? 560 : nil)
                        .padding(12)
                        .offset(x: placement == .trailing ? dragOffset : 0, y: placement == .top ? -dragOffset : 0)
                        .gesture(dismissDrag(placement: placement))
                        .frame(
                            maxWidth: .infinity, maxHeight: .infinity,
                            alignment: placement == .trailing ? .topTrailing : .top
                        )
                        .transition(menuTransition(placement))
                        .zIndex(2)
                }
            }
            .animation(menuAnimation, value: menuOpen)
            .animation(Motion.scaling, value: session.scaling)
            .animation(Motion.statusChange, value: session.statsMode)
            .animation(Motion.statusChange, value: controllers.inputPaused)
            .animation(Motion.statusChange, value: session.showTouchControls)
            .animation(Motion.reducedFade, value: controllers.chordProgress > 0)
            .animation(Motion.statusChange, value: session.keyboardText == nil)
        }
        .background(Color.black)
        .contentShape(.rect)
        #if os(iOS)
        // Off while touch controls are up: two thumbs landing together is normal play there.
        .gesture(TwoFingerTap(isEnabled: !session.showTouchControls) { toggleMenu(byTouch: true) })
        .statusBarHidden()
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        #endif
        .persistentSystemOverlays(.hidden)
        // Without this iOS holds touches near the screen edges while it checks for its own edge
        // gestures, which made the on-screen buttons need a short hold.
        #if os(iOS)
        .defersSystemGestures(on: .all)
        #endif
        .background { keyboardShortcuts }
        .onChange(of: controllers.chordCount) { toggleMenu(byTouch: false) }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.6), trigger: controllers.chordCount) { _, _ in model.settings.haptics }
        .onChange(of: controllers.lastConnectionEvent) { _, event in
            if let event { showToast(for: event) }
        }
        .onChange(of: session.phase == .reconnecting) { _, reconnecting in video.setPaused(reconnecting) }
        .onChange(of: session.lowerQualitySuggested) { offerLowerQuality() }
        .onChange(of: session.keyboardText == nil) { _, closed in controllers.keyboardTyping = !closed }
        .onDisappear {
            video.stop()
            MainThreadStallMonitor.shared.stop()
        }
        .onChange(of: session.showTouchControls) { _, showing in
            if !showing { controllers.setTouchState(ControllerState()) }
        }
        .task {
            MainThreadStallMonitor.shared.start()
            if session.secrets != nil { video.startNetwork(relay: session.frames, codec: session.launch.hevc ? .hevc : .h264) } else { video.start() }
            #if DEBUG
            if model.debugOpenMenu { openMenu(byTouch: false) }
            if model.debugScreen == "reconnecting" { session.connectionLost(recovers: false) }
            #endif
            if session.offerTouchControls {
                session.offerTouchControls = false
                offerTouchControls()
            }
            try? await Task.sleep(for: .seconds(3))
            withAnimation(Motion.grabberHide) { grabberVisible = false }
        }
    }

    // MARK: Toasts (UX_SPEC §3.6 controller events, §3.7)

    private func showToast(for event: ControllerManager.ConnectionEvent) {
        if event.connected {
            session.showTouchControls = false
            toast = Toast(title: "Controller connected", detail: event.name, systemImage: "gamecontroller.fill")
        } else {
            #if os(iOS)
            toast = Toast(
                title: "Controller disconnected", detail: event.name, systemImage: "gamecontroller",
                actionTitle: "Show touch controls", duration: .seconds(5),
                action: { session.showTouchControls = true }
            )
            #else
            toast = Toast(title: "Controller disconnected", detail: event.name, systemImage: "gamecontroller")
            #endif
        }
    }

    /// Dynamic bitrate (client side): loss stayed high, so offer one step down. Reconnects; Settings unchanged.
    private func offerLowerQuality() {
        guard (model.sessionOverride ?? model.settings).loweredForLoss() != nil else { return }
        toast = Toast(
            title: "Connection is struggling", detail: String(format: "%.0f%% of frames lost", session.lossPercent),
            systemImage: "wifi.exclamationmark", actionTitle: "Lower quality", duration: .seconds(8),
            action: { model.lowerQuality() }
        )
    }

    /// "Ask" setting, first stream with no controller: offer once (AppModel remembers it was asked).
    private func offerTouchControls() {
        #if os(iOS)
        toast = Toast(
            title: "No controller found", detail: "You can change this in Settings.", systemImage: "hand.tap",
            actionTitle: "Use touch controls", duration: .seconds(6),
            action: { session.showTouchControls = true }
        )
        #endif
    }

    /// Esc on iPad; ⌃⌘M on Mac, where Esc belongs to the game. Keyboard toggles don't slide (UX_SPEC §6).
    /// ⌃⌘F on Mac toggles full screen (fewer compositor frames).
    private var keyboardShortcuts: some View {
        ZStack {
            Button("Stream menu") { toggleMenu(byTouch: false) }
                #if os(macOS)
            .keyboardShortcut("m", modifiers: [.control, .command])
                #else
            .keyboardShortcut(.escape, modifiers: [])
                #endif
            #if os(macOS)
            Button("Full Screen") { toggleFullScreen() }
                .keyboardShortcut("f", modifiers: [.control, .command])
            #endif
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func menuTransition(_ placement: MenuPlacement) -> AnyTransition {
        if reduceMotion || menuAnimation == Motion.menuKey { return .opacity }
        return .move(edge: placement == .trailing ? .trailing : .top).combined(with: .opacity)
    }

    private func toggleMenu(byTouch: Bool) {
        menuOpen ? closeMenu(byTouch: byTouch) : openMenu(byTouch: byTouch)
    }

    private func openMenu(byTouch: Bool) {
        menuAnimation = reduceMotion ? Motion.reducedFade : (byTouch ? Motion.menuTouch : Motion.menuKey)
        dragOffset = 0
        menuOpen = true
    }

    private func closeMenu(byTouch: Bool) {
        menuAnimation = reduceMotion ? Motion.reducedFade : (byTouch ? Motion.menuTouch : Motion.menuKey)
        menuOpen = false
    }

    /// Swipe the menu back the way it came. Follows the finger, rubber-bands the wrong way,
    /// and a quick flick is enough (projected end point, not distance).
    private func dismissDrag(placement: MenuPlacement) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                let raw = placement == .trailing ? value.translation.width : -value.translation.height
                dragOffset = raw >= 0 ? raw : -rubberBand(-raw)
            }
            .onEnded { value in
                let projected = placement == .trailing ? value.predictedEndTranslation.width : -value.predictedEndTranslation.height
                if projected > 120 {
                    closeMenu(byTouch: true)
                } else {
                    withAnimation(Motion.menuTouch) { dragOffset = 0 }
                }
            }
    }

    private func rubberBand(_ overshoot: CGFloat, dimension: CGFloat = 300, constant: CGFloat = 0.55) -> CGFloat {
        (overshoot * dimension * constant) / (dimension + constant * overshoot)
    }
}

/// Where the menu sits: top sheet on a portrait phone, trailing panel everywhere else (UX_SPEC §3.6).
enum MenuPlacement {
    case top, trailing
    init(size: CGSize) {
        self = size.height > size.width && size.width < 500 ? .top : .trailing
    }
}

/// The small pill at the top. Visible for 3 s, then invisible but still tappable.
private struct Grabber: View {
    let visible: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(.white.opacity(0.55))
                .frame(width: 40, height: 5)
                .frame(width: 88, height: Metrics.minTouch)
                .contentShape(.rect)
                .opacity(visible ? 1 : 0.011)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open stream menu")
    }
}

#if os(iOS)
/// Two-finger tap anywhere opens the menu (UX_SPEC §3.6). SwiftUI has no touch-count tap, so use UIKit's.
private struct TwoFingerTap: UIGestureRecognizerRepresentable {
    var isEnabled = true
    let action: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer()
        recognizer.numberOfTouchesRequired = 2
        recognizer.cancelsTouchesInView = false
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UITapGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
        if recognizer.state == .ended { action() }
    }
}
#endif

// MARK: - Test pattern

/// Colour bars plus a sweeping bar and frame counter, so stutter and dropped frames are visible by eye.
struct TestPatternView: View {
    let scaling: ScalingMode
    /// Freezes on the last frame, like a real stream that stopped receiving.
    var paused = false
    private let aspect: CGFloat = 16 / 9

    var body: some View {
        GeometryReader { proxy in
            let size = videoSize(in: proxy.size)
            TimelineView(.animation(minimumInterval: nil, paused: paused)) { timeline in
                Canvas { context, canvasSize in
                    Self.draw(&context, size: canvasSize, time: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
            .frame(width: size.width, height: size.height)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .clipped()
    }

    private func videoSize(in box: CGSize) -> CGSize {
        guard box.width > 0, box.height > 0 else { return box }
        switch scaling {
        case .fill:
            return box
        case .fit:
            let w = min(box.width, box.height * aspect)
            return CGSize(width: w, height: w / aspect)
        case .zoom:
            let w = max(box.width, box.height * aspect)
            return CGSize(width: w, height: w / aspect)
        }
    }

    nonisolated private static let bars: [Color] = [
        Color(red: 0.75, green: 0.75, blue: 0.75), Color(red: 0.75, green: 0.75, blue: 0),
        Color(red: 0, green: 0.75, blue: 0.75), Color(red: 0, green: 0.75, blue: 0),
        Color(red: 0.75, green: 0, blue: 0.75), Color(red: 0.75, green: 0, blue: 0),
        Color(red: 0, green: 0, blue: 0.75),
    ]

    nonisolated private static func draw(_ context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let barWidth = size.width / CGFloat(bars.count)
        for (i, color) in bars.enumerated() {
            context.fill(Path(CGRect(x: CGFloat(i) * barWidth, y: 0, width: barWidth + 1, height: size.height * 0.75)), with: .color(color))
        }
        context.fill(Path(CGRect(x: 0, y: size.height * 0.75, width: size.width, height: size.height * 0.25)), with: .color(Color(white: 0.08)))

        // Sweeping bar: one pass every 2 s. Any hitch shows as a jump.
        let phase = time.truncatingRemainder(dividingBy: 2) / 2
        let x = phase * size.width
        context.fill(Path(CGRect(x: x - 6, y: size.height * 0.75, width: 12, height: size.height * 0.25)), with: .color(.white))

        let frame = Int(time * 60) % 100_000
        let label = Text("TEST PATTERN · 1920×1080 · 60   frame \(frame)")
            .font(.system(size: max(11, size.height * 0.03), weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
        let center = CGPoint(x: size.width / 2, y: size.height * 0.375)
        let resolved = context.resolve(label)
        let textSize = resolved.measure(in: size)
        let bg = CGRect(x: center.x - textSize.width / 2 - 14, y: center.y - textSize.height / 2 - 8, width: textSize.width + 28, height: textSize.height + 16)
        context.fill(Path(roundedRect: bg, cornerRadius: 8), with: .color(.black.opacity(0.7)))
        context.draw(resolved, at: center)
    }
}

// MARK: - Stats overlay

/// Top-leading chip, 2 Hz, monospaced, colour by threshold. No animation on number changes.
struct StatsOverlay: View {
    let start: Date
    /// Real numbers from the video pipeline. Nil until the first frame, or when it isn't running.
    var live: StreamStats? = nil
    /// Frames lost in the last second (dynamic bitrate monitor), 0...100.
    var lossPercent: Double = 0
    /// The console's own target bitrate (CONNECTIONQUALITY field 1), 0 when not known. Unit probably kbps (S-020 B2),
    /// so it's shown raw with "kbps?" until a live check confirms it.
    var targetKbps = 0
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
            let stats = live ?? SimulatedStats.at(seconds: timeline.date.timeIntervalSince(start))
            // Pulled here at the overlay's own 2 Hz, so input and the stall monitor never re-render the view.
            let inputMs = model.controllers.lastInputMs
            let stall = MainThreadStallMonitor.shared.snapshot
            let stages = LatencyProbe.shared.summary
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
                row("Latency", StatsFormatter.latency(stats.frameLatencyMs), stats.frameLatencyLevel)
                // End-to-end breakdown, p50/p95 over the last second.
                stageRow("· Assembly", stages[.assembly])
                stageRow("· Decode", stages[.decode])
                stageRow("· Present", stages[.present])
                stageRow("· Total", stages[.total])
                stageRow("· Input→send", stages[.input])
                row("Display", String(format: "%.0f Hz", stages.refreshHz), .normal)
                row("Input", StatsFormatter.decode(inputMs), inputMs > 16 ? .warning : .normal)
                row(
                    "UI stall", String(format: "%.0f ms · %d", stall.lastSecondMaxMs, stall.count),
                    stall.lastSecondMaxMs > MainThreadStallMonitor.thresholdMs ? .warning : .normal)
                row("RTT", StatsFormatter.rtt(stats.rttMs), stats.rttLevel)
                row("Decode", StatsFormatter.decode(stats.decodeMs), stats.decodeLevel)
                if model.settings.metalRenderer {
                    row("Render", StatsFormatter.render(stats.renderMs), stats.renderMs > 4 ? .warning : .normal)
                    row("Late", StatsFormatter.dropped(stats.droppedAtPresent), .normal)
                }
                row("Dropped", StatsFormatter.dropped(stats.droppedFrames), stats.dropsLevel)
                row("Loss", String(format: "%.0f %%", lossPercent), lossPercent > 5 ? .critical : lossPercent > 1 ? .warning : .normal)
                row("Bitrate", StatsFormatter.bitrate(stats.bitrateMbps), .normal)
                if targetKbps > 0 { row("Target", "\(targetKbps) kbps?", .normal) }
                row("Range", stats.hdr ? "HDR" : "SDR", .normal)
            }
            .font(.caption.monospaced().weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .glassPanel(in: RoundedRectangle(cornerRadius: Metrics.chipRadius, style: .continuous), overVideo: true)
            .transaction { $0.animation = nil }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Stream stats")
        }
    }

    private func stageRow(_ label: String, _ p: LatencyBreakdown.Percentiles) -> some View {
        row(label, p.count == 0 ? "–" : String(format: "%.1f / %.1f", p.p50, p.p95), .normal)
    }

    private func row(_ label: String, _ value: String, _ level: StatLevel) -> some View {
        GridRow {
            Text(label).foregroundStyle(.white.opacity(0.75))
            Text(value)
                .foregroundStyle(color(level))
                .gridColumnAlignment(.trailing)
        }
    }

    private func color(_ level: StatLevel) -> Color {
        switch level {
        case .normal: Palette.textPrimary
        case .warning: Palette.warning
        case .critical: Palette.danger
        }
    }
}

// MARK: - Menu

struct StreamMenu: View {
    @Bindable var session: StreamSession
    let video: VideoFeed
    let end: () -> Void
    var close: () -> Void = {}
    @Environment(AppModel.self) private var model

    /// The stats choice is remembered for the next session.
    private var statsBinding: Binding<StreamSettings.StatsOverlay> {
        Binding(
            get: { session.statsMode },
            set: {
                session.statsMode = $0
                model.settings.statsOverlay = $0
            }
        )
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let quality = (video.stats ?? SimulatedStats.at(seconds: timeline.date.timeIntervalSince(session.startedStreamingAt ?? .now))).quality
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.console.name)
                            .font(.headline)
                        Text((video.failed ? "Drawn test pattern" : video.summary) + (session.awayMode ? " · Away mode" : ""))
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer(minLength: 8)
                    QualityBadge(quality: quality)
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Scaling")
                    Picker("Scaling", selection: $session.scaling) {
                        ForEach(ScalingMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                VStack(spacing: 0) {
                    Picker("Stats", selection: statsBinding) {
                        ForEach(StreamSettings.StatsOverlay.allCases) { Text($0.title).tag($0) }
                    }
                    .frame(minHeight: Metrics.minTouch)
                    if session.microphoneEnabled {
                        Toggle("Mute microphone", isOn: Binding(get: { session.micMuted }, set: { session.setMicMuted($0) }))
                            .toggleStyle(.switch)
                            .frame(minHeight: Metrics.minTouch)
                    }
                    #if os(iOS)
                    Toggle("Touch controls", isOn: $session.showTouchControls)
                        .toggleStyle(.switch)
                        .frame(minHeight: Metrics.minTouch)
                    Button {
                        session.showTouchControls = true
                        session.editingTouchLayout = true
                        close()
                    } label: {
                        Label("Edit touch layout", systemImage: "slider.horizontal.below.square.and.square.filled")
                            .frame(maxWidth: .infinity, minHeight: Metrics.minTouch, alignment: .leading)
                    }
                    .buttonStyle(.pressable)
                    #else
                    Button {
                        toggleFullScreen()
                        close()
                    } label: {
                        Label("Full Screen  ⌃⌘F", systemImage: "arrow.up.left.and.arrow.down.right")
                            .frame(maxWidth: .infinity, minHeight: Metrics.minTouch, alignment: .leading)
                    }
                    .buttonStyle(.pressable)
                    #endif
                }
                .font(.subheadline)

                #if DEBUG
                HStack(spacing: 8) {
                    Button("Drop 3 s") { session.connectionLost(recovers: true) }
                    Button("Drop for good") { session.connectionLost(recovers: false) }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .accessibilityHint("Debug only. Simulates losing the connection.")
                #endif

                if session.secrets != nil {
                    Button { model.endSession(rest: !model.settings.restConsoleWhenDone) } label: {
                        Text(model.settings.restConsoleWhenDone ? "End, keep PS5 on" : "End and rest PS5")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: Metrics.minTouch)
                            .background(.white.opacity(0.12), in: .capsule)
                    }
                    .buttonStyle(.pressable)
                }

                Button(role: .destructive, action: end) {
                    Text(session.secrets != nil && model.settings.restConsoleWhenDone ? "End and rest PS5" : "End session")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.danger)
                        .frame(maxWidth: .infinity, minHeight: Metrics.minTouch)
                        .background(Palette.danger.opacity(0.2), in: .capsule)
                }
                .buttonStyle(.pressable)
            }
        }
        .foregroundStyle(Palette.textPrimary)
        .tint(Palette.good)
        .padding(18)
        // Glass darkened for video, so it stays legible over bright, moving frames (UX_SPEC 5.4).
        .glassPanel(in: RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous), overVideo: true)
    }
}

/// Compact stats: one dot coloured by connection quality. Tap for the full chip.
private struct CompactStatsDot: View {
    let start: Date
    var live: StreamStats?
    let expand: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let quality = (live ?? SimulatedStats.at(seconds: timeline.date.timeIntervalSince(start))).quality
            Button(action: expand) {
                Circle()
                    .fill(QualityBadge.tint(quality))
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
                    .frame(width: Metrics.minTouch, height: Metrics.minTouch, alignment: .topLeading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .animation(Motion.statusChange, value: quality)
            .accessibilityLabel("Connection \(quality.title). Show stats")
        }
    }
}

/// Away mode (VPN-sized packets) is on for this connection.
private struct AwayBadge: View {
    var body: some View {
        Label("Away", systemImage: "lock.shield")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .glassPanel(in: Capsule(), overVideo: true)
            .accessibilityLabel("Away mode on")
    }
}

/// Top bar while editing the touch layout.
private struct TouchLayoutEditBar: View {
    let canReset: Bool
    let reset: () -> Void
    let done: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text("Drag to move · pinch to resize · tap to hide")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Button("Reset", action: reset)
                .disabled(!canReset)
                .font(.footnote.weight(.semibold))
            Button("Done", action: done)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.accent)
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassPanel(in: Capsule(), overVideo: true)
    }
}

/// The controller dropped mid-stream: neutral input is held until one reconnects.
private struct InputPausedPill: View {
    var body: some View {
        Label("Controller disconnected · input paused", systemImage: "gamecontroller")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassPanel(in: Capsule(), overVideo: true)
            .accessibilityLabel("Controller disconnected. Input paused until a controller connects.")
    }
}

private struct QualityBadge: View {
    let quality: ConnectionQuality

    var body: some View {
        HStack(spacing: 6) {
            Circle().frame(width: 7, height: 7)
            Text(quality.title).font(.caption.weight(.semibold))
        }
        .foregroundStyle(Self.tint(quality))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Self.tint(quality).opacity(0.16), in: .capsule)
        .animation(Motion.statusChange, value: quality)
        .accessibilityLabel("Connection \(quality.title)")
    }

    static func tint(_ quality: ConnectionQuality) -> Color {
        switch quality {
        case .good: Palette.good
        case .okay: Palette.warning
        case .poor: Palette.danger
        }
    }
}

// MARK: - Chord ring

/// Fills while the controller menu chord is held, so the player knows it's working (UX_SPEC §3.6).
private struct ChordRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.55))
            Circle().stroke(.white.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "line.3.horizontal")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
        }
        .frame(width: 36, height: 36)
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
    }
}

/// Shown while a real session runs: video isn't decoded yet (M5), so show what the transport sees.
struct LiveSessionPanel: View {
    let console: String
    let stats: RemotePlaySession.Stats

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 10) {
                Text("Connected to \(console)").font(.title3.weight(.semibold))
                Text("Waiting for the first picture…").font(.subheadline).foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow { Text("Video packets"); Text("\(stats.videoPackets)").monospacedDigit() }
                    GridRow { Text("Audio packets"); Text("\(stats.audioPackets)").monospacedDigit() }
                    GridRow { Text("Bitrate"); Text("\(stats.bitrateKbps) kbps").monospacedDigit() }
                    GridRow { Text("Frames built"); Text("\(stats.framesAssembled) (FEC \(stats.framesRecoveredByFEC), lost \(stats.framesLost))").monospacedDigit() }
                    GridRow { Text("MAC failures"); Text("\(stats.macFailures)").monospacedDigit() }
                    if !stats.videoProfiles.isEmpty { GridRow { Text("Profiles"); Text(stats.videoProfiles.joined(separator: ", ")) } }
                }
                .font(.footnote)
            }
            .foregroundStyle(.white)
            .padding()
        }
    }
}

// MARK: - Text entry (S-019 5)

/// The console asked for text: a native field, pre-filled with what the console's field holds.
/// Every edit goes to the console; Done accepts, Cancel rejects.
private struct KeyboardEntryBar: View {
    /// The field's text as the session knows it; a console-side edit (0x0024) changes it.
    let current: String
    let edited: (String) -> Void
    let finish: (Bool) -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(current: String, edited: @escaping (String) -> Void, finish: @escaping (Bool) -> Void) {
        _text = State(initialValue: current)
        self.current = current
        self.edited = edited
        self.finish = finish
    }

    var body: some View {
        HStack(spacing: 10) {
            Button("Cancel") { finish(false) }
            TextField("Text for the console", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit { finish(true) }
                .onChange(of: text) { _, new in edited(new) }
            Button("Done") { finish(true) }
                .fontWeight(.semibold)
        }
        .padding(10)
        .glassPanel(in: RoundedRectangle(cornerRadius: Metrics.chipRadius, style: .continuous), overVideo: true)
        .frame(maxWidth: 560)
        .onAppear { focused = true }
        .onChange(of: current) { _, new in if new != text { text = new } }
    }
}

#if os(macOS)
/// Full screen skips the window compositor, which can add a frame of latency.
@MainActor func toggleFullScreen() {
    (NSApp.keyWindow ?? NSApp.mainWindow)?.toggleFullScreen(nil)
}
#endif
