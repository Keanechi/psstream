import Foundation

/// User settings. Defaults follow UX_SPEC §3.8.
public struct StreamSettings: Sendable, Hashable, Codable {
    public enum Quality: String, Sendable, Codable, CaseIterable, Identifiable {
        case auto, p720, p1080, p1440, p2160
        public var id: Self { self }
        public var title: String {
            switch self {
            case .auto: "Auto"
            case .p720: "720p"
            case .p1080: "1080p"
            case .p1440: "1440p"
            case .p2160: "4K"
            }
        }
        /// 1440p and 4K are only offered on iPad and Mac.
        public var needsLargeScreen: Bool { self == .p1440 || self == .p2160 }
    }

    public enum FrameRate: Int, Sendable, Codable, CaseIterable, Identifiable {
        case fps60 = 60, fps30 = 30
        public var id: Self { self }
        public var title: String { "\(rawValue) fps" }
    }

    public enum Codec: String, Sendable, Codable, CaseIterable, Identifiable {
        case automatic, h264
        public var id: Self { self }
        public var title: String {
            switch self {
            case .automatic: "Automatic (HEVC)"
            case .h264: "H.264"
            }
        }
    }

    public enum TouchControls: String, Sendable, Codable, CaseIterable, Identifiable {
        /// Stored as "ask" for old settings; behaves as Auto (shown when no controller is in use).
        case ask, always, never
        public var id: Self { self }
        public var title: String { self == .ask ? "Auto" : rawValue.capitalized }
    }

    /// The stats overlay: one coloured quality dot by default (tap to expand), the full chip, or nothing.
    public enum StatsOverlay: String, Sendable, Codable, CaseIterable, Identifiable {
        case off, compact, full
        public var id: Self { self }
        public var title: String { rawValue.capitalized }
    }

    /// Requested video bitrate. Automatic follows the resolution (transport.md 6.4: 720p 10, 1080p 15 Mb/s).
    public enum Bitrate: Int, Sendable, Codable, CaseIterable, Identifiable {
        case automatic = 0, mbps5 = 5_000, mbps10 = 10_000, mbps15 = 15_000, mbps20 = 20_000, mbps30 = 30_000
        public var id: Self { self }
        public var title: String { self == .automatic ? "Automatic" : "\(rawValue / 1000) Mb/s" }
    }

    /// How long an on-screen button must be held before it counts. Instant is the default.
    public enum ButtonResponse: String, Sendable, Codable, CaseIterable, Identifiable {
        case instant, normal, deliberate
        public var id: Self { self }
        public var title: String { rawValue.capitalized }
        public var delay: Duration {
            switch self {
            case .instant: .zero
            case .normal: .milliseconds(50)
            case .deliberate: .milliseconds(120)
            }
        }
    }

    public enum MenuShortcut: String, Sendable, Codable, CaseIterable, Identifiable {
        case optionsCreate, holdTouchpad
        public var id: Self { self }
        public var title: String {
            switch self {
            case .optionsCreate: "Options + Create"
            case .holdTouchpad: "Hold touchpad"
            }
        }
    }

    public var quality: Quality = .auto
    public var frameRate: FrameRate = .fps60
    public var codec: Codec = .automatic
    public var defaultScaling: ScalingMode = .fit
    public var touchControls: TouchControls = .ask
    public var haptics: Bool = true
    public var menuShortcut: MenuShortcut = .optionsCreate
    /// Legacy switch, replaced by `awayMode` (false there means Off).
    public var vpnModeForRemote: Bool = true
    /// Legacy switch, replaced by `statsOverlay` (true there means Full).
    public var showStatsOverlay: Bool = false
    /// Legacy: where earlier builds kept the PSN account ID. The app moves it to the Keychain and
    /// clears it here, so new builds never write it. Kept only so old settings still decode.
    public var psnAccountID: String?
    /// Stored optional so settings saved before this existed still decode.
    private var buttonResponseSetting: ButtonResponse?
    private var bitrateSetting: Bitrate?
    private var restWhenDoneSetting: Bool?
    private var keepSessionSetting: KeepSession?
    private var dynamicBitrateSetting: Bool?
    private var wakeOnPlaySetting: Bool?
    private var pauseInputOnDropSetting: Bool?
    private var networkCheckSetting: Bool?
    private var metalRendererSetting: Bool?
    private var highFrameRateSetting: AutoSwitch?
    private var upscalingSetting: AutoSwitch?
    private var awayModeSetting: AutoSwitch?
    private var statsOverlaySetting: StatsOverlay?
    private var hdrSetting: AutoSwitch?
    private var adaptiveTriggersSetting: Bool?
    private var microphoneSetting: Bool?
    private var textEntrySetting: Bool?

    /// Report real loss so the console adapts its bitrate, and suggest a lower preset when loss stays
    /// high. Off: report no loss so the console holds the chosen bitrate. Default on.
    public var dynamicBitrate: Bool {
        get { dynamicBitrateSetting ?? true }
        set { dynamicBitrateSetting = newValue }
    }
    /// One-tap Play on a resting console wakes it first. Default on.
    public var wakeOnPlay: Bool {
        get { wakeOnPlaySetting ?? true }
        set { wakeOnPlaySetting = newValue }
    }
    /// When the controller drops mid-stream, send neutral input and hold it until one reconnects. Default on.
    public var pauseInputOnControllerDrop: Bool {
        get { pauseInputOnDropSetting ?? true }
        set { pauseInputOnDropSetting = newValue }
    }
    /// Show Wi-Fi / cellular / VPN and warn about weak paths before connecting. Default on.
    public var networkCheck: Bool {
        get { networkCheckSetting ?? true }
        set { networkCheckSetting = newValue }
    }
    /// Metal renderer (ADR 0005). Off uses AVSampleBufferDisplayLayer. Default on.
    public var metalRenderer: Bool {
        get { metalRendererSetting ?? true }
        set { metalRendererSetting = newValue }
    }
    /// 120 Hz frame pacing. Auto: on unless Low Power Mode.
    public var highFrameRate: AutoSwitch {
        get { highFrameRateSetting ?? .auto }
        set { highFrameRateSetting = newValue }
    }
    /// MetalFX upscaling. Auto: on when the stream is smaller than the view.
    public var upscaling: AutoSwitch {
        get { upscalingSetting ?? .auto }
        set { upscalingSetting = newValue }
    }
    /// Away mode (small packets for Tailscale/VPN). Auto: for consoles off the local subnet or marked VPN.
    public var awayMode: AutoSwitch {
        get { awayModeSetting ?? (vpnModeForRemote ? .auto : .off) }
        set { awayModeSetting = newValue }
    }
    /// Type into the console's text fields with this device's keyboard. Default on.
    public var textEntry: Bool {
        get { textEntrySetting ?? true }
        set { textEntrySetting = newValue }
    }
    /// Send this device's microphone to the console (party/game chat). Default off; needs mic permission.
    public var microphone: Bool {
        get { microphoneSetting ?? false }
        set { microphoneSetting = newValue }
    }
    /// Pass the console's adaptive trigger effects to a DualSense. Default on.
    public var adaptiveTriggers: Bool {
        get { adaptiveTriggersSetting ?? true }
        set { adaptiveTriggersSetting = newValue }
    }
    /// HDR video (HEVC only). Auto: on when the display can show HDR (EDR). S-019 2.1.
    public var hdr: AutoSwitch {
        get { hdrSetting ?? .auto }
        set { hdrSetting = newValue }
    }
    public var statsOverlay: StatsOverlay {
        get { statsOverlaySetting ?? (showStatsOverlay ? .full : .compact) }
        set { statsOverlaySetting = newValue }
    }
    public var keepSession: KeepSession {
        get { keepSessionSetting ?? .s30 }
        set { keepSessionSetting = newValue }
    }
    /// "Rest PS5 when I finish": send the rest-mode ctrl message before disconnecting. Default on.
    public var restConsoleWhenDone: Bool {
        get { restWhenDoneSetting ?? true }
        set { restWhenDoneSetting = newValue }
    }
    public var bitrate: Bitrate {
        get { bitrateSetting ?? .automatic }
        set { bitrateSetting = newValue }
    }

    /// What to ask the console for. Only the resolutions the spec lists as working (transport.md 6.4);
    /// 1440p and 4K are uncertain (OPEN_QUESTIONS T6) and fall back to 1080p. Auto means 1080p60 on a LAN.
    public var launchSpec: LaunchSpec { launchSpec(vpn: false) }

    /// `vpn`: the console is reached through a tunnel (Tailscale), so ask for smaller packets.
    /// `displayHDR`: the screen can show HDR, which is what HDR Auto follows.
    public func launchSpec(vpn: Bool, displayHDR: Bool = false) -> LaunchSpec {
        var spec = LaunchSpec()
        if vpn { spec.mtu = LaunchSpec.vpnMTU }
        switch quality {
        case .p720: (spec.width, spec.height) = (1280, 720)
        case .auto, .p1080, .p1440, .p2160: (spec.width, spec.height) = (1920, 1080)
        }
        spec.maxFPS = frameRate.rawValue
        spec.bitrateKbps = bitrate == .automatic ? (spec.height == 720 ? 10_000 : 15_000) : bitrate.rawValue
        spec.hevc = codec == .automatic
        spec.hdr = spec.hevc && hdr.resolve(automatic: displayHDR)
        spec.reportLoss = dynamicBitrate
        spec.textEntry = textEntry
        return spec
    }
    public var buttonResponse: ButtonResponse {
        get { buttonResponseSetting ?? .instant }
        set { buttonResponseSetting = newValue }
    }

    public init() {}
}

/// A three-way setting: decide automatically, or force on / off.
public enum AutoSwitch: String, Sendable, Codable, CaseIterable, Identifiable {
    case auto, on, off
    public var id: Self { self }
    public var title: String { rawValue.capitalized }

    /// `automatic` is what Auto means right now.
    public func resolve(automatic: Bool) -> Bool {
        switch self {
        case .auto: automatic
        case .on: true
        case .off: false
        }
    }
}

/// How the video fills the window. UX_SPEC §3.6.
public enum ScalingMode: String, Sendable, Codable, CaseIterable, Identifiable {
    /// Whole picture visible, letterboxed.
    case fit
    /// Stretched to the window edges (may distort).
    case fill
    /// Cropped to fill the window, aspect kept.
    case zoom

    public var id: Self { self }
    public var title: String {
        switch self {
        case .fit: "Fit"
        case .fill: "Fill"
        case .zoom: "Zoom"
        }
    }
}
