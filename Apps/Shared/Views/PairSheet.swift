import SwiftUI
import RemotePlayKit

/// UX_SPEC §3.4. Real PIN registration (S-011 pairing.md). Needs the PSN account ID once.
struct PairSheet: View {
    let console: Console

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var text = ""
    @State private var accountID = ""
    @State private var phase: Phase = .entering
    @State private var errorMessage: String?
    @State private var shakes = 0
    @State private var successTick = 0
    @State private var errorTick = 0
    @FocusState private var fieldFocused: Bool

    private enum Phase { case entering, pairing, paired }

    private var code: PairingCode { PairingCode(text) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "On your console, open Settings › System › Remote Play.")
                    step(2, "Choose Link Device (some versions call it Pair Device).")
                    step(3, "Enter the 8-digit code it shows.")
                }

                if model.psnAccountID == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("PSN account ID", text: $accountID)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .textFieldStyle(.roundedBorder)
                        Text(PSNAccountHelp.text)
                            .font(.footnote)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }

                Label("Pairing with \(console.address.value)", systemImage: "network")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityLabel("Pairing with the console at \(console.address.value)")

                codeBoxes
                    .modifier(ShakeEffect(shakes: CGFloat(shakes)))
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                    .onTapGesture { fieldFocused = true }
                    .overlay {
                        // The real input. Invisible, but focused so the number pad shows and paste works.
                        TextField("", text: $text)
                            .focused($fieldFocused)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                            .opacity(0.02)
                            .disabled(phase != .entering)
                            .accessibilityLabel("Pairing code")
                            .accessibilityValue(code.digits.map { String($0) }.joined(separator: " "))
                    }

                statusLine
                    .frame(maxWidth: .infinity, minHeight: 22)

                Spacer()

                Text("Pairing is saved in this device's Keychain.")
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            .padding(Metrics.screenMargin)
            // No background: the system sheet is Liquid Glass at partial heights (UX_SPEC 5.4).
            .navigationTitle("Pair with \(console.name)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { fieldFocused = true }
            .onChange(of: text) { _, newValue in
                let cleaned = PairingCode(newValue).digits
                if cleaned != newValue { text = cleaned; return }
                if !cleaned.isEmpty { errorMessage = nil }
                if PairingCode(cleaned).isComplete { submit() }
            }
            .sensoryFeedback(.success, trigger: successTick)
            .sensoryFeedback(.error, trigger: errorTick)
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 420)
        #endif
    }

    private var codeBoxes: some View {
        HStack(spacing: 16) {
            group(0..<4)
            group(4..<8)
        }
        .opacity(phase == .pairing ? 0.5 : 1)
        .animation(Motion.statusChange, value: phase)
        .accessibilityHidden(true)
    }

    private func group(_ range: Range<Int>) -> some View {
        HStack(spacing: 6) {
            ForEach(range, id: \.self) { i in
                let active = i == code.digits.count && phase == .entering && fieldFocused
                Text(code.digit(at: i).map { String($0) } ?? "")
                    .font(.title.monospaced().weight(.semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: 36, height: 48)
                    .background(Palette.surface, in: .rect(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(borderColor(active: active), lineWidth: 1.5)
                    }
            }
        }
    }

    private func borderColor(active: Bool) -> Color {
        if errorMessage != nil { return Palette.danger }
        if phase == .paired || active { return Palette.accent }
        return Palette.hairline
    }

    @ViewBuilder
    private var statusLine: some View {
        switch phase {
        case .entering:
            if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(Palette.danger)
                    .multilineTextAlignment(.center)
            }
        case .pairing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Pairing…").foregroundStyle(Palette.textSecondary)
            }
            .font(.subheadline)
        case .paired:
            Label("Paired", systemImage: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n).")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(Palette.textSecondary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Palette.textPrimary)
        }
    }

    private func submit() {
        guard phase == .entering else { return }
        if model.psnAccountID == nil {
            guard PSNAccountID.parse(accountID) != nil else { fail("Enter your PSN account ID first (a long number)."); return }
            model.psnAccountIDText = accountID.trimmingCharacters(in: .whitespaces)
        }
        let submitted = code
        phase = .pairing
        Task { @MainActor in
            if let error = await model.pair(console, pin: submitted.digits) {
                fail(error.message)
            } else {
                phase = .paired
                successTick += 1
                try? await Task.sleep(for: .seconds(0.8))
                dismiss()
            }
        }
    }

    private func fail(_ message: String) {
        phase = .entering
        errorMessage = message
        errorTick += 1
        text = ""
        if !reduceMotion {
            withAnimation(.linear(duration: 0.3)) { shakes += 1 }
        }
        fieldFocused = true
    }
}

/// Two horizontal shakes of ±8 pt per increment of `shakes`. UX_SPEC §6.
private struct ShakeEffect: GeometryEffect {
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(shakes * .pi * 4), y: 0))
    }
}

/// One line on what the PSN account ID is. We don't log in to PSN, so the user types it once.
enum PSNAccountHelp {
    static let text = "Your numeric PSN account ID (a long number, not your sign-in name). PSSTream sends it to your console only, once, when pairing."
}
