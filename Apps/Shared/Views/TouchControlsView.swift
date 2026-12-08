#if os(iOS)
import SwiftUI
import RemotePlayKit

/// On-screen controls for touch devices. UX_SPEC §3.7.
///
/// Layout: shoulders in the top corners, Options/Create small at the top centre, d-pad bottom-left,
/// face buttons bottom-right. Sticks float: they appear where a thumb lands on the empty part of the
/// left or right half. Face buttons are plain circles with a small dot that points to their position,
/// never PlayStation shapes (CLAUDE.md, No Sony branding).
struct TouchControlsView: View {
    let haptics: Bool
    /// Where the player moved, resized or hid each group (saved per console).
    var layout = TouchLayout()
    /// Edit mode: drag to move, pinch to resize, tap to hide. No input is sent meanwhile.
    var editing = false
    var onLayoutChange: (TouchLayout) -> Void = { _ in }
    let onChange: (ControllerState) -> Void
    /// Touch-down time, for the Input latency stat.
    var onTouch: (Double) -> Void = { _ in }

    @State private var buttons: ControllerState.Buttons = []
    @State private var leftStick: SIMD2<Float> = .zero
    @State private var rightStick: SIMD2<Float> = .zero
    @State private var pressCount = 0
    /// Live drag / pinch while editing, committed to `layout` when the gesture ends.
    @State private var liveMove: (control: TouchLayout.Control, offset: CGSize)?
    @State private var livePinch: (control: TouchLayout.Control, scale: CGFloat)?
    /// Drag and pinch run together; the edit is saved once, when the last of them ends.
    @State private var dragging = false
    @State private var pinching = false
    /// Each group's frame before its offset and scale, to keep it on screen.
    @State private var homes: [TouchLayout.Control: CGRect] = [:]
    private static let space = "touchControls"

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 420
            let button: CGFloat = compact ? 46 : 54
            let area = proxy.size
            ZStack {
                HStack(spacing: 0) {
                    FloatingStick(value: $leftStick, label: "Left stick")
                    FloatingStick(value: $rightStick, label: "Right stick")
                }
                .allowsHitTesting(!editing)

                VStack {
                    HStack(alignment: .top) {
                        placed(.leftShoulders, in: area) {
                            VStack(alignment: .leading, spacing: 8) {
                                shoulder("L2", .l2Trigger)
                                shoulder("L1", .l1)
                            }
                        }
                        Spacer()
                        placed(.system, in: area) {
                            VStack(spacing: 8) {
                                HStack(spacing: 10) {
                                    small("Create", systemImage: "square.and.arrow.up", .create)
                                    touchpad
                                    small("Options", systemImage: "line.3.horizontal", .options)
                                }
                                small("Home", systemImage: "house.fill", .home)
                            }
                        }
                        Spacer()
                        placed(.rightShoulders, in: area) {
                            VStack(alignment: .trailing, spacing: 8) {
                                shoulder("R2", .r2Trigger)
                                shoulder("R1", .r1)
                            }
                        }
                    }
                    Spacer()
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            placed(.l3, in: area) { stickClick("L3", .l3) }
                            placed(.dpad, in: area) { dpad(size: button) }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 10) {
                            placed(.r3, in: area) { stickClick("R3", .r3) }
                            placed(.faceButtons, in: area) { faceButtons(size: button) }
                        }
                    }
                }
                .padding(.horizontal, compact ? 20 : 28)
                .padding(.bottom, compact ? 12 : 24)
                // Leave the top strip for the menu grabber.
                .padding(.top, Metrics.minTouch + 4)
            }
            .coordinateSpace(.named(Self.space))
        }
        // Sticks go through here; buttons send straight from their touch handler (see `binding`).
        .onChange(of: snapshot) { _, new in onChange(new) }
        .sensoryFeedback(.impact(weight: .light), trigger: pressCount) { _, _ in haptics }
        .onDisappear { onChange(ControllerState()) }
    }

    /// Triggers are digital on touch: pressed is full pull.
    private var snapshot: ControllerState { state(buttons: buttons) }

    private func state(buttons: ControllerState.Buttons) -> ControllerState {
        var s = ControllerState()
        s.buttons = buttons.subtracting([.l2Trigger, .r2Trigger])
        s.l2 = buttons.contains(.l2Trigger) ? 1 : 0
        s.r2 = buttons.contains(.r2Trigger) ? 1 : 0
        s.leftStick = leftStick
        s.rightStick = rightStick
        return s
    }

    private func binding(for b: ControllerState.Buttons) -> Binding<Bool> {
        Binding(
            get: { buttons.isSuperset(of: b) },
            set: { pressed in
                var next = buttons
                if pressed {
                    if !next.isSuperset(of: b) { pressCount += 1 }
                    next.formUnion(b)
                } else {
                    next.subtract(b)
                }
                buttons = next
                // Send this edge now, synchronously: waiting for SwiftUI's next update could merge a fast
                // press with its release. Every edge gets its own state.
                onChange(state(buttons: next))
            }
        )
    }

    // MARK: Custom layout

    /// Applies the saved placement; in edit mode adds the move / resize / hide gestures.
    @ViewBuilder
    private func placed<Content: View>(_ control: TouchLayout.Control, in area: CGSize, @ViewBuilder _ content: () -> Content) -> some View {
        let p = shown(control, in: area)
        content()
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Self.space)) }, action: { homes[control] = $0 })
            .allowsHitTesting(!editing && !p.hidden)
            .opacity(p.hidden ? (editing ? 0.3 : 0) : 1)
            .overlay {
                if editing {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Palette.accent.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .overlay(alignment: .topTrailing) {
                            if p.hidden {
                                Image(systemName: "eye.slash.fill").font(.caption2).padding(4)
                            }
                        }
                        .contentShape(.rect)
                        .gesture(editGesture(control, in: area))
                        .onTapGesture { change { $0.toggleHidden(control) } }
                        .overlay(alignment: .topLeading) {
                            if !layout.isDefault(control) {
                                Button {
                                    change { $0.reset(control) }
                                } label: {
                                    Image(systemName: "arrow.uturn.backward.circle.fill")
                                        .font(.body)
                                        .foregroundStyle(Palette.onAccent, Palette.accent)
                                        .frame(width: 32, height: 32)
                                        .contentShape(.rect)
                                }
                                .offset(x: -14, y: -14)
                                .accessibilityLabel("Reset \(control.title)")
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("\(control.title), \(p.hidden ? "hidden" : "shown")")
                        .accessibilityHint("Drag to move, pinch to resize, tap to hide or show.")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction(named: "Reset") { change { $0.reset(control) } }
                }
            }
            .scaleEffect(p.scale)
            .offset(x: p.dx * area.width, y: p.dy * area.height)
            .accessibilityHidden(p.hidden && !editing)
    }

    /// The placement as drawn: saved, plus any live drag or pinch, kept fully on screen.
    private func shown(_ control: TouchLayout.Control, in area: CGSize) -> TouchLayout.Placement {
        var p = layout.placement(control)
        if let live = liveMove, live.control == control, area.width > 0, area.height > 0 {
            p.dx += live.offset.width / area.width
            p.dy += live.offset.height / area.height
        }
        if let live = livePinch, live.control == control {
            p.scale = min(max(p.scale * live.scale, TouchLayout.scaleRange.lowerBound), TouchLayout.scaleRange.upperBound)
        }
        guard let home = homes[control] else { return p }
        return TouchLayout.clamped(p, home: home, area: area)
    }

    private func editGesture(_ control: TouchLayout.Control, in area: CGSize) -> some Gesture {
        let drag = DragGesture(minimumDistance: 4, coordinateSpace: .global)  // the view moves under the finger
            .onChanged {
                dragging = true
                liveMove = (control, $0.translation)
            }
            .onEnded { _ in
                dragging = false
                if !pinching { commit(control, in: area) }
            }
        let pinch = MagnifyGesture()
            .onChanged {
                pinching = true
                livePinch = (control, $0.magnification)
            }
            .onEnded { _ in
                pinching = false
                if !dragging { commit(control, in: area) }
            }
        return drag.simultaneously(with: pinch)
    }

    /// Saves what's on screen (already clamped) once the drag and pinch have both ended.
    private func commit(_ control: TouchLayout.Control, in area: CGSize) {
        let p = shown(control, in: area)
        liveMove = nil
        livePinch = nil
        let current = layout.placement(control)
        guard area.width > 0, area.height > 0 else { return }
        change {
            $0.move(control, byFraction: p.dx - current.dx, p.dy - current.dy)
            $0.setScale(control, p.scale)
        }
    }

    private func change(_ edit: (inout TouchLayout) -> Void) {
        var next = layout
        edit(&next)
        onLayoutChange(next)
    }

    // MARK: Pieces

    private func shoulder(_ title: String, _ b: ControllerState.Buttons) -> some View {
        HoldButton(isPressed: binding(for: b), label: title) { pressed in
            Text(title)
                .font(.footnote.weight(.semibold).monospaced())
                .frame(width: 64, height: 34)
                .background(Capsule().fill(.white.opacity(pressed ? 0.45 : 0.16)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
        }
    }

    private func small(_ title: String, systemImage: String, _ b: ControllerState.Buttons) -> some View {
        HoldButton(isPressed: binding(for: b), label: title) { pressed in
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .frame(width: 40, height: 28)
                .background(Capsule().fill(.white.opacity(pressed ? 0.45 : 0.16)))
        }
    }

    /// Touchpad click (the console's touchpad button). Touches aren't sent yet, only the click.
    private var touchpad: some View {
        HoldButton(isPressed: binding(for: .touchpad), label: "Touchpad") { pressed in
            Image(systemName: "rectangle")
                .font(.caption.weight(.semibold))
                .frame(width: 84, height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(pressed ? 0.45 : 0.16)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1))
        }
    }

    /// Stick press (L3/R3) as its own small button: pressing a floating stick would move it.
    private func stickClick(_ title: String, _ b: ControllerState.Buttons) -> some View {
        HoldButton(isPressed: binding(for: b), label: title + " (stick press)") { pressed in
            Text(title)
                .font(.caption.weight(.semibold).monospaced())
                .frame(width: 44, height: 30)
                .background(Capsule().fill(.white.opacity(pressed ? 0.45 : 0.16)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
        }
    }

    private func faceButtons(size: CGFloat) -> some View {
        let gap = size * 0.95
        return ZStack {
            face(.faceTop, "Top button", dot: .top, size: size).offset(y: -gap)
            face(.faceLeft, "Left button", dot: .leading, size: size).offset(x: -gap)
            face(.faceRight, "Right button", dot: .trailing, size: size).offset(x: gap)
            face(.faceBottom, "Bottom button", dot: .bottom, size: size).offset(y: gap)
        }
        .frame(width: size + gap * 2, height: size + gap * 2)
    }

    private func face(_ b: ControllerState.Buttons, _ label: String, dot: Alignment, size: CGFloat) -> some View {
        HoldButton(isPressed: binding(for: b), label: label) { pressed in
            Circle()
                .fill(.white.opacity(pressed ? 0.5 : 0.18))
                .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1))
                .overlay(alignment: dot) {
                    Circle().fill(.white.opacity(0.85)).frame(width: 6, height: 6).padding(8)
                }
                .frame(width: size, height: size)
                .scaleEffect(pressed ? 0.94 : 1)
        }
    }

    private func dpad(size: CGFloat) -> some View {
        let gap = size * 0.9
        return ZStack {
            arrow(.dpadUp, "chevron.up", "D-pad up", size: size).offset(y: -gap)
            arrow(.dpadLeft, "chevron.left", "D-pad left", size: size).offset(x: -gap)
            arrow(.dpadRight, "chevron.right", "D-pad right", size: size).offset(x: gap)
            arrow(.dpadDown, "chevron.down", "D-pad down", size: size).offset(y: gap)
        }
        .frame(width: size + gap * 2, height: size + gap * 2)
    }

    private func arrow(_ b: ControllerState.Buttons, _ symbol: String, _ label: String, size: CGFloat) -> some View {
        HoldButton(isPressed: binding(for: b), label: label) { pressed in
            Image(systemName: symbol)
                .font(.body.weight(.bold))
                .frame(width: size * 0.9, height: size * 0.9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(pressed ? 0.45 : 0.16)))
        }
    }
}

private extension ControllerState.Buttons {
    // View-only bits for the digital L2/R2 buttons. Converted to analog values in `snapshot`.
    static let l2Trigger = ControllerState.Buttons(rawValue: 1 << 30)
    static let r2Trigger = ControllerState.Buttons(rawValue: 1 << 31)
}

/// A control that is "down" while a finger is on it, like a real button. Several can be held at once.
/// Touches come from a UIKit view (`PressSurface`), so every touch-down and touch-up is reported the
/// moment it happens, even when spamming, instead of waiting for SwiftUI's gesture updates.
private struct HoldButton<Content: View>: View {
    @Binding var isPressed: Bool
    let label: String
    @ViewBuilder let content: (Bool) -> Content
    @State private var down = false
    @Environment(\.buttonPressDelay) private var delay
    @Environment(\.touchDown) private var touchDown
    @State private var pending: Task<Void, Never>?

    var body: some View {
        content(down)
            .foregroundStyle(.white.opacity(0.9))
            .overlay { PressSurface { pressed, time in handle(pressed, at: time) } }
            .animation(.spring(response: 0.18, dampingFraction: 1), value: down)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { isPressed = true; isPressed = false }
    }

    /// Instant registers on touch-down; Normal/Deliberate wait and ignore shorter touches.
    private func handle(_ pressed: Bool, at time: Double) {
        down = pressed
        pending?.cancel()
        guard pressed else { isPressed = false; return }
        touchDown(time)
        if delay == .zero { isPressed = true; return }
        pending = Task { @MainActor in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { isPressed = true }
        }
    }
}

/// Transparent UIKit view reporting (pressed, event time) on first finger down and last finger up.
private struct PressSurface: UIViewRepresentable {
    let onChange: (Bool, Double) -> Void

    func makeUIView(context: Context) -> PressView {
        let view = PressView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: PressView, context: Context) { view.onChange = onChange }

    final class PressView: UIView {
        var onChange: ((Bool, Double) -> Void)?
        private var touching = Set<UITouch>()

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isMultipleTouchEnabled = true
        }
        required init?(coder: NSCoder) { fatalError() }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            let wasEmpty = touching.isEmpty
            touching.formUnion(touches)
            if wasEmpty { onChange?(true, event?.timestamp ?? ProcessInfo.processInfo.systemUptime) }
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches, event) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches, event) }

        private func lift(_ touches: Set<UITouch>, _ event: UIEvent?) {
            touching.subtract(touches)
            if touching.isEmpty { onChange?(false, event?.timestamp ?? ProcessInfo.processInfo.systemUptime) }
        }
    }
}

/// A stick that appears where the thumb lands and follows it. Value is -1...1 with +y up,
/// matching GameController.
private struct FloatingStick: View {
    @Binding var value: SIMD2<Float>
    let label: String
    @State private var origin: CGPoint?
    @State private var knob: CGSize = .zero
    @GestureState private var active = false
    private let radius: CGFloat = 56

    var body: some View {
        GeometryReader { _ in
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(.rect)
                if let origin {
                    Circle()
                        .strokeBorder(.white.opacity(0.35), lineWidth: 2)
                        .background(Circle().fill(.white.opacity(0.08)))
                        .frame(width: radius * 2, height: radius * 2)
                        .position(origin)
                    Circle()
                        .fill(.white.opacity(0.5))
                        .frame(width: 52, height: 52)
                        .position(x: origin.x + knob.width, y: origin.y + knob.height)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($active) { _, state, _ in state = true }
                    .onChanged { g in
                        let start = origin ?? g.startLocation
                        origin = start
                        var dx = g.location.x - start.x
                        var dy = g.location.y - start.y
                        let length = (dx * dx + dy * dy).squareRoot()
                        if length > radius {
                            dx *= radius / length
                            dy *= radius / length
                        }
                        knob = CGSize(width: dx, height: dy)
                        value = SIMD2(Float(dx / radius), Float(-dy / radius))
                    }
            )
            // Fires on end and on cancel, so the stick always springs back to centre.
            .onChange(of: active) { _, isActive in if !isActive { reset() } }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private func reset() {
        origin = nil
        knob = .zero
        value = .zero
    }
}
extension EnvironmentValues {
    /// Settings › Controls › Button response.
    @Entry var buttonPressDelay: Duration = .zero
    /// Reports touch-down time for the Input latency stat.
    @Entry var touchDown: @MainActor (Double) -> Void = { _ in }
}
#endif
