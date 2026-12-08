import SwiftUI
import RemotePlayKit
#if os(iOS)
import UIKit
#endif

/// UX_SPEC §3.8. A sheet on iPhone/iPad, the Settings window (⌘,) on Mac.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model

        Form {
            Section("Stream") {
                Picker("Quality", selection: $model.settings.quality) {
                    ForEach(availableQualities) { Text($0.title).tag($0) }
                }
                Picker("Frame rate", selection: $model.settings.frameRate) {
                    ForEach(StreamSettings.FrameRate.allCases) { Text($0.title).tag($0) }
                }
                Picker("Bitrate", selection: $model.settings.bitrate) {
                    ForEach(StreamSettings.Bitrate.allCases) { Text($0.title).tag($0) }
                }
                Picker("Codec", selection: $model.settings.codec) {
                    ForEach(StreamSettings.Codec.allCases) { Text($0.title).tag($0) }
                }
                Picker("Default scaling", selection: $model.settings.defaultScaling) {
                    ForEach(ScalingMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Dynamic bitrate", isOn: $model.settings.dynamicBitrate)
                Picker("HDR", selection: $model.settings.hdr) {
                    ForEach(AutoSwitch.allCases) { Text($0.title).tag($0) }
                }
                .disabled(model.settings.codec == .h264)
            }

            Section {
                Toggle("Metal renderer", isOn: $model.settings.metalRenderer)
                Picker("120 Hz frame pacing", selection: $model.settings.highFrameRate) {
                    ForEach(AutoSwitch.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!model.settings.metalRenderer)
                Picker("MetalFX upscaling", selection: $model.settings.upscaling) {
                    ForEach(AutoSwitch.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!model.settings.metalRenderer)
                Picker("Stats overlay", selection: $model.settings.statsOverlay) {
                    ForEach(StreamSettings.StatsOverlay.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Display")
            } footer: {
                Text(
                    """
                    Metal shows each new frame at the next screen refresh. Auto pacing uses 120 Hz unless Low Power \
                    Mode is on; Auto upscaling sharpens the picture when it's shown bigger than it's streamed. Turn \
                    Metal off to use the system video layer instead.
                    """
                )
            }

            Section {
                GlowColorPicker()
            } header: {
                Text("Appearance")
            } footer: {
                Text("The colour that drifts behind your console on the home screen.")
            }

            Section {
                TextField("PSN account ID", text: accountIDBinding)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            } header: {
                Text("Account")
            } footer: {
                Text(PSNAccountHelp.text)
            }

            Section("Controls") {
                Picker("Touch controls", selection: $model.settings.touchControls) {
                    ForEach(StreamSettings.TouchControls.allCases) { Text($0.title).tag($0) }
                }
                Picker("Button response", selection: $model.settings.buttonResponse) {
                    ForEach(StreamSettings.ButtonResponse.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Haptics and rumble", isOn: $model.settings.haptics)
                Toggle("Adaptive triggers", isOn: $model.settings.adaptiveTriggers)
                Toggle("Keyboard text entry", isOn: $model.settings.textEntry)
                Toggle("Microphone", isOn: $model.settings.microphone)
                    .onChange(of: model.settings.microphone) { _, on in
                        guard on else { return }
                        Task {
                            // Turning it on asks for access; a "no" turns the switch back off.
                            if await !MicrophoneCapture.requestPermission() { model.settings.microphone = false }
                        }
                    }
                Toggle("Pause input when controller drops", isOn: $model.settings.pauseInputOnControllerDrop)
                Picker("Menu shortcut", selection: $model.settings.menuShortcut) {
                    ForEach(StreamSettings.MenuShortcut.allCases) { Text($0.title).tag($0) }
                }
            }

            Section {
                Picker("Away mode (VPN)", selection: $model.settings.awayMode) {
                    ForEach(AutoSwitch.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Network check before connecting", isOn: $model.settings.networkCheck)
                Toggle("Wake console on Play", isOn: $model.settings.wakeOnPlay)
                Toggle("Rest PS5 when I finish", isOn: $model.settings.restConsoleWhenDone)
                Picker("Keep session when I leave", selection: $model.settings.keepSession) {
                    ForEach(StreamSettings.KeepSession.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Network")
            } footer: {
                Text(
                    """
                    Away mode keeps packets small so they fit through Tailscale and other VPNs; Auto turns it on for consoles \
                    that aren't on this network. Dynamic bitrate offers a lower quality when frames keep getting lost. \
                    "Keep session when I leave" holds the stream while you switch apps or lock the screen, then ends it \
                    cleanly. On iPhone and iPad, iOS only allows about 30 seconds in the background, so longer settings end \
                    a little before that.
                    """
                )
            }

            Section {
                NavigationLink("About PSSTream") { AboutView() }
            } footer: {
                Text(AboutView.disclaimer)
            }
        }
        .tint(Palette.good)
        .formStyle(.grouped)
        .navigationTitle("Settings")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        #else
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }

    private var accountIDBinding: Binding<String> {
        Binding(
            get: { model.psnAccountIDText ?? "" },
            set: { text in
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                model.psnAccountIDText = trimmed.isEmpty ? nil : trimmed
            }
        )
    }

    /// 1440p and 4K only on iPad and Mac.
    /// Only what the console is known to stream (transport.md 6.4). 1440p/4K wait on OPEN_QUESTIONS T6.
    private var availableQualities: [StreamSettings.Quality] { [.auto, .p720, .p1080] }
}

struct AboutView: View {
    static let disclaimer = "Not affiliated with or endorsed by Sony Interactive Entertainment."

    var body: some View {
        VStack(spacing: 16) {
            AppMark()
                .frame(width: 64, height: 64)
            Wordmark(height: 52)
            Text("Version \(version)")
                .font(.subheadline)
                .foregroundStyle(Palette.textSecondary)
            Text("Works with PS5 and PS4 consoles.")
                .font(.subheadline)
                .foregroundStyle(Palette.textSecondary)
            Text(Self.disclaimer)
                .font(.footnote)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.bg.ignoresSafeArea())
        .navigationTitle("About")
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.1"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
