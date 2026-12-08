import SwiftUI
import RemotePlayKit

/// Full-screen dark container: connect flow, then the stream in the same place, so there is
/// no jump to black when video starts. UX_SPEC §3.5 and §3.6.
struct StreamContainerView: View {
    let session: StreamSession
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch session.phase {
            case .connecting:
                ConnectProgressView(session: session) { model.endSession() }
                    .transition(.opacity)
            case .failed(let title, let detail):
                ConnectErrorView(
                    title: title,
                    detail: detail,
                    retryTitle: session.startedStreamingAt == nil ? "Try again" : "Reconnect",
                    backTitle: session.startedStreamingAt == nil ? "Back" : "Back to consoles",
                    retry: { session.start() },
                    back: { model.endSession() }
                )
                .transition(.opacity)
            case .streaming, .reconnecting:
                StreamView(session: session)
                    .overlay {
                        if session.phase == .reconnecting {
                            ReconnectingOverlay()
                                .transition(.opacity)
                        }
                    }
                    .animation(Motion.reconnectDim, value: session.phase)
                    .transition(.opacity)
            }
        }
        .animation(Motion.firstFrame, value: session.isOnVideo)
        .environment(\.colorScheme, .dark)
        #if os(macOS)
        // The game owns the window: no title or toolbar over the video (UX_SPEC principle 2).
        .ignoresSafeArea()
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #endif
        // Soft tap on the very first frame only, not on every reconnect (UX_SPEC §7).
        .sensoryFeedback(.impact(flexibility: .soft), trigger: session.startedStreamingAt) { old, new in old == nil && new != nil }
    }
}

struct ConnectProgressView: View {
    let session: StreamSession
    let cancel: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text("CONNECTING TO")
                    .font(.caption.weight(.semibold))
                    .tracking(1.4)
                    .foregroundStyle(Palette.textSecondary)
                Text(session.console.name)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(session.console.model.displayName)
                    .font(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 56)

            Spacer(minLength: 24)

            ConnectRing(step: currentIndex + 1, total: session.steps.count, title: currentTitle)

            Spacer(minLength: 24)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(session.steps, id: \.self) { step in
                    StepRow(step: step, state: state(of: step))
                }
            }
            .frame(maxWidth: 300, alignment: .leading)

            VStack(spacing: 12) {
                if let network = session.networkTitle {
                    NetworkCheckBanner(title: network, warning: session.networkWarning)
                }
                if let note = session.waitingNote {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)
                        .transition(.opacity)
                } else if case .connecting(.waking) = session.phase {
                    Text("Waking it from rest. This can take up to 20 seconds.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)
                        .transition(.opacity)
                }
            }
            .padding(.top, 20)

            Spacer(minLength: 24)

            // What we asked the console for, so the wait feels deliberate.
            HStack(spacing: 8) {
                SpecChip(text: model.settings.quality.title)
                SpecChip(text: model.settings.frameRate.title)
                SpecChip(text: model.settings.codec.title)
            }
            .padding(.bottom, 16)

            Button("Cancel", action: cancel)
                .font(.headline)
                .foregroundStyle(Palette.textPrimary)
                .frame(maxWidth: 400, minHeight: 52)
                .contentShape(.capsule)
                .glassPanel(in: Capsule(), interactive: true)
                .buttonStyle(.pressable)
                .keyboardShortcut(.cancelAction)
        }
        .animation(Motion.statusChange, value: session.phase)
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                AmbientGlow()
                LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
        }
    }

    private var currentIndex: Int {
        if case .connecting(let step) = session.phase, let index = session.steps.firstIndex(of: step) { return index }
        return max(0, session.steps.count - 1)
    }

    private var currentTitle: String {
        if case .connecting(let step) = session.phase { return step.title }
        return "Ready"
    }

    private func state(of step: ConnectStep) -> StepRow.Status {
        if session.isDone(step) { return .done }
        if case .connecting(step) = session.phase { return .current }
        return .todo
    }
}

private struct StepRow: View {
    enum Status { case done, current, todo }
    let step: ConnectStep
    let state: Status

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                switch state {
                case .done:
                    Circle().fill(Palette.good.opacity(0.18))
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Palette.good)
                case .current:
                    Circle().strokeBorder(Palette.textPrimary, lineWidth: 2)
                    Circle().fill(Palette.textPrimary).frame(width: 8, height: 8)
                case .todo:
                    Circle().strokeBorder(.white.opacity(0.18), lineWidth: 2)
                }
            }
            .frame(width: 22, height: 22)
            .opacity(state == .current && pulse ? 0.45 : 1)

            Text(step.title)
                .font(.body.weight(state == .current ? .semibold : .regular))
                .foregroundStyle(state == .todo ? Color(white: 0.4) : (state == .done ? Palette.textSecondary : Palette.textPrimary))
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .done ? "Done" : state == .current ? "In progress" : "Waiting")
        .onAppear { startPulse() }
        .onChange(of: state) { _, _ in startPulse() }
    }

    private func startPulse() {
        pulse = false
        guard state == .current, !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { pulse = true }
    }
}

/// Glass disc with a sweeping arc and "2/3" in the middle (UX_SPEC §3.5).
private struct ConnectRing: View {
    let step: Int
    let total: Int
    let title: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(.clear)
                .glassPanel(in: Circle())
            Circle()
                .stroke(Palette.textPrimary.opacity(0.08), lineWidth: 2)
                .padding(10)
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let turn = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(
                        AngularGradient(colors: [Palette.textPrimary.opacity(0), Palette.textPrimary], center: .center, startAngle: .zero, endAngle: .degrees(100)),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(turn * 360))
                    .padding(10)
            }
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(step)").font(.system(size: 32, weight: .semibold)).monospacedDigit()
                    Text("/\(total)").font(.subheadline.weight(.medium)).foregroundStyle(Palette.textSecondary)
                }
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(Palette.textPrimary)
        }
        .frame(width: 168, height: 168)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step) of \(total), \(title)")
    }
}

struct SpecChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassPanel(in: Capsule())
    }
}

struct ConnectErrorView: View {
    let title: String
    let detail: String
    var retryTitle = "Try again"
    var backTitle = "Back"
    let retry: () -> Void
    let back: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(Palette.warning)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            Spacer()
            VStack(spacing: 8) {
                Button(retryTitle, action: retry)
                    .buttonStyle(.primary)
                Button(backTitle, action: back)
                    .font(.headline)
                    .foregroundStyle(Palette.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .buttonStyle(.pressable)
                    .keyboardShortcut(.cancelAction)
            }
            .frame(maxWidth: 400)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
    }
}

/// Network check before connecting: what we're on, plus one warning if the path looks weak. Never blocks.
private struct NetworkCheckBanner: View {
    let title: String
    let warning: String?

    var body: some View {
        VStack(spacing: 6) {
            Label(title, systemImage: warning == nil ? "wifi" : "exclamationmark.triangle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(warning == nil ? Palette.textSecondary : Palette.warning)
            if let warning {
                Text(warning)
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 300)
        .background(.white.opacity(warning == nil ? 0 : 0.06), in: .rect(cornerRadius: Metrics.buttonRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Last frame dimmed to 40 % with a quiet spinner (UX_SPEC §3.6).
private struct ReconnectingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                Text("Reconnecting…")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Reconnecting")
    }
}
