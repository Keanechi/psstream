import SwiftUI

/// A short message that slides in from the top of the stream (UX_SPEC §3.6, §5.4, §6).
struct Toast: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var detail: String?
    var systemImage: String
    var actionTitle: String?
    var duration: Duration = .seconds(2)
    /// Not compared: two toasts are equal when they show the same thing.
    var action: (@MainActor () -> Void)?

    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

/// Shows one toast at a time at the top centre. Auto-dismisses, swipe up to dismiss early.
struct ToastHost: View {
    @Binding var toast: Toast?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragY: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            if let toast {
                card(toast)
                    .offset(y: min(0, dragY) + max(0, dragY) * 0.15)
                    .gesture(
                        DragGesture(minimumDistance: 6)
                            .onChanged { dragY = $0.translation.height }
                            .onEnded { value in
                                if value.predictedEndTranslation.height < -30 {
                                    dismiss()
                                } else {
                                    withAnimation(Motion.toastIn) { dragY = 0 }
                                }
                            }
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .top).combined(with: .opacity).animation(Motion.toastIn),
                                removal: .move(edge: .top).combined(with: .opacity).animation(Motion.toastOut)
                            )
                    )
                    .task(id: toast.id) {
                        dragY = 0
                        try? await Task.sleep(for: toast.duration)
                        if self.toast?.id == toast.id { dismiss() }
                    }
                    .padding(.top, 10)
                    .padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? Motion.reducedFade : Motion.toastIn, value: toast?.id)
    }

    private func dismiss() {
        withAnimation(reduceMotion ? Motion.reducedFade : Motion.toastOut) { toast = nil }
    }

    private func card(_ toast: Toast) -> some View {
        HStack(spacing: 12) {
            Image(systemName: toast.systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title).font(.subheadline.weight(.semibold))
                if let detail = toast.detail {
                    Text(detail).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
            if let title = toast.actionTitle, let action = toast.action {
                Spacer(minLength: 4)
                Button(title) {
                    action()
                    dismiss()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .frame(minHeight: Metrics.minTouch)
                .buttonStyle(.pressable)
            }
        }
        .foregroundStyle(Palette.textPrimary)
        .padding(.leading, 16)
        .padding(.trailing, toast.actionTitle == nil ? 18 : 12)
        .frame(minHeight: 48)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 420)
        .glassPanel(in: Capsule(), overVideo: true)
        // .contain keeps the action button reachable; .combine would swallow it.
        .accessibilityElement(children: .contain)
    }
}
