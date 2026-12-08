import SwiftUI

/// UX_SPEC §3.1. Shown once. The Local Network prompt is triggered by "Find my console" (wired in M2).
struct FirstLaunchView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 28) {
                AppMark()
                    .frame(width: 52, height: 52)
                    .frame(width: 88, height: 88)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                VStack(alignment: .leading, spacing: 12) {
                    Wordmark(height: 40)
                        .padding(.leading, -4)
                    Text("Play from anywhere in your home.")
                        .font(.largeTitle.bold())
                        .foregroundStyle(Palette.textPrimary)
                    Text("Stream your console to this device over Wi-Fi, with your controller or touch. Works with PS5 and PS4 consoles.")
                        .font(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(.top, 72)

            Spacer(minLength: 32)

            VStack(spacing: 16) {
                Text("Next, your device will ask to find devices on your network. That's how we see your console.")
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                Button("Find my console") {
                    model.hasOnboarded = true
                    model.checkLocalNetwork()
                    model.scan()
                }
                .buttonStyle(.primary)

                Button("Add by address instead") {
                    model.hasOnboarded = true
                    model.showingAdd = true
                }
                .font(.body.weight(.medium))
                .foregroundStyle(Palette.accent)
                .frame(minHeight: Metrics.minTouch)
                .buttonStyle(.pressable)
            }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack(alignment: .top) {
                Palette.bg
                AmbientGlow()
            }
            .ignoresSafeArea()
        }
    }
}
