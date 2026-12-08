import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import Observation
import RemotePlayKit

/// App-wide state. Saved consoles live in a `ConsoleLibrary` on disk; sample consoles are a
/// separate, unsaved library shown while "Show sample consoles" is on.
@MainActor
@Observable
final class AppModel {
    private(set) var library: ConsoleLibrary {
        didSet { persistLibrary() }
    }
    private var samples = ConsoleLibrary(consoles: AppModel.makeSamples())
    /// Sample consoles show every card state. Only debug `-screen` launches turn them on,
    /// so real users (and Keane's phone) see only their own consoles.
    private var showSamples = false

    var settings: StreamSettings {
        didSet {
            persistSettings()
            applyControllerSettings()
        }
    }

    /// Game controllers and touch controls. Started once from `RootView`.
    /// Routes controller and touch input to the live session.
    let inputRouter = InputRouter()
    /// Wi-Fi / cellular / VPN, for the network check before connecting.
    let network = NetworkMonitor()
    @ObservationIgnored lazy var controllers = ControllerManager(sink: inputRouter)

    var hasOnboarded: Bool {
        didSet { defaults.set(hasOnboarded, forKey: Keys.onboarded) }
    }

    /// Non-nil while connecting or streaming. Drives the full-screen stream view.
    var session: StreamSession?

    var isScanning = false
    var localNetwork: LocalNetworkStatus = .unknown
    var showingAdd = false
    var showingSettings = false
    var editingConsole: Console?
    var pairingConsole: Console?
    var offlineConsole: Console?
    /// Console-list toast (wake progress). UX_SPEC §6.
    var toast: Toast?
    private(set) var wakingConsoleID: Console.ID?

    private let defaults: UserDefaults
    private let discovery: any ConsoleDiscovering
    private let libraryURL: URL
    private var scanTask: Task<Void, Never>?

    init(
        defaults: UserDefaults = .standard,
        discovery: any ConsoleDiscovering = LANDiscovery(),
        libraryURL: URL = AppModel.defaultLibraryURL
    ) {
        self.defaults = defaults
        self.discovery = discovery
        self.libraryURL = libraryURL
        hasOnboarded = defaults.bool(forKey: Keys.onboarded)
        if let data = defaults.data(forKey: Keys.settings),
           let saved = try? JSONDecoder().decode(StreamSettings.self, from: data) {
            settings = saved
        } else {
            settings = StreamSettings()
        }
        if let data = try? Data(contentsOf: libraryURL),
           let saved = try? JSONDecoder().decode(ConsoleLibrary.self, from: data) {
            library = saved
        } else {
            library = ConsoleLibrary()
        }
        // A console only counts as paired if its secrets are in the Keychain.
        for console in library.consoles where console.isPaired && ConsoleSecrets.load(for: console.id) == nil {
            library.markPaired(console.id, false)
        }
        samples.lastPlayedID = samples.consoles.first?.id
        migrateAccountID()
        applyControllerSettings()
        #if DEBUG
        applyDebugLaunchArguments()
        #endif
    }

    // MARK: Consoles

    var consoles: [Console] {
        (showSamples ? samples.consoles : []) + library.consoles
    }

    /// The hero card (UX_SPEC §3.2): the last played console, if it is still listed.
    var heroConsole: Console? {
        let id = library.lastPlayedID ?? (showSamples ? samples.lastPlayedID : nil)
        return consoles.first { $0.id == id }
    }

    var gridConsoles: [Console] {
        consoles.filter { $0.id != heroConsole?.id }
    }

    func console(withID id: Console.ID) -> Console? {
        consoles.first { $0.id == id }
    }

    private func isSample(_ id: Console.ID) -> Bool {
        samples.console(id) != nil
    }

    /// Applies a change to whichever library holds the console.
    private func mutate(_ id: Console.ID, _ change: (inout ConsoleLibrary) -> Void) {
        if isSample(id) { change(&samples) } else { change(&library) }
    }

    /// One tap on a card. UX_SPEC §3.2 status table.
    func tap(_ console: Console) {
        switch console.primaryAction {
        case .connect:
            startSession(with: console)
        case .wakeAndConnect:
            if isSample(console.id) || !settings.wakeOnPlay {
                if isSample(console.id) { startSession(with: console); return }
                toast = Toast(
                    title: "\(console.name) is resting", detail: "Wake it first, or turn on Wake console on Play in Settings.",
                    systemImage: "moon.zzz", actionTitle: "Wake", duration: .seconds(5),
                    action: { [weak self] in self?.wake(console) }
                )
            } else if ConsoleSecrets.load(for: console.id)?.wakeCredential == nil {
                pairingConsole = console
            } else {
                startSession(with: console, wakeFirst: true)
            }
        case .pair:
            pairingConsole = console
        case .explainOffline:
            offlineConsole = console
        }
    }

    /// `wakeFirst`: one-tap Play on a resting console. The connect screen shows Waking, then Connecting.
    /// `override`: settings for this session only (the "Lower quality" suggestion).
    func startSession(with console: Console, slowForReview: Bool = false, wakeFirst: Bool = false, override: StreamSettings? = nil) {
        let settings = override ?? self.settings
        if isSample(console.id) {
            samples.lastPlayedID = console.id
            library.lastPlayedID = nil
        } else {
            library.lastPlayedID = console.id
        }
        let session = StreamSession(
            console: console,
            scaling: settings.defaultScaling,
            statsMode: settings.statsOverlay,
            slowForReview: slowForReview,
            microphone: settings.microphone
        )
        if wakeFirst {
            session.wakeFirst = { [weak self] in await self?.wakeAndWait(console) ?? false }
        }
        if settings.dynamicBitrate { session.lossMonitor = LossMonitor() }
        switch TouchControlsPolicy.atStreamStart(
            setting: settings.touchControls,
            controllerConnected: controllers.isControllerInUse,
            alreadyAsked: defaults.bool(forKey: Keys.askedTouchControls)
        ) {
        case .show: session.showTouchControls = true
        case .hide: break
        case .ask:
            session.offerTouchControls = true
            defaults.set(true, forKey: Keys.askedTouchControls)
        }
        controllers.clearInputPause()
        session.secrets = ConsoleSecrets.load(for: console.id)
        session.previousSessionUnclean = defaults.bool(forKey: Self.uncleanKey)
        if session.secrets != nil { defaults.set(true, forKey: Self.uncleanKey) } // cleared by a clean end
        session.onRemoteClosed = { [weak self] in self?.defaults.set(false, forKey: Self.uncleanKey) }
        session.touchLayout = console.touchLayout ?? TouchLayout()
        session.onFeedback = { [controllers] in controllers.apply($0) }
        session.inputRouter = inputRouter
        self.session = session
        // VPN mode: the setting is on and the console is marked VPN or isn't on any local (non-tunnel) subnet,
        // e.g. reached over a Tailscale subnet route from cellular. Resolving a hostname can block (getaddrinfo),
        // so it runs off the main actor; the connect screen is already up meanwhile.
        let address = console.address
        Task { [weak self] in
            let isLocal = await Task.detached { NetworkPath.isLocal(address) }.value
            guard let self, self.session === session else { return }
            let vpn = AwayMode.isOn(
                global: settings.awayMode, console: console.awayMode, markedVPN: console.vpnMode, isLocal: isLocal)
            session.awayMode = vpn
            session.launch = settings.launchSpec(vpn: vpn, displayHDR: Self.displaySupportsHDR)
            if settings.networkCheck, let snapshot = self.network.snapshot {
                session.networkTitle = snapshot.title
                session.networkWarning = snapshot.warning(awayMode: vpn)
            }
            print("[psstream] VPN mode \(vpn ? "on" : "off"), mtu \(session.launch.mtu)")
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            session.launch.sendInputState = !args.contains("-noinput")
            session.launch.sendCongestion = !args.contains("-nocongestion")
            #endif
            session.start()
        }
    }

    /// HDR Auto: the display can show brighter than SDR white (EDR headroom above 1).
    private static var displaySupportsHDR: Bool {
        #if os(iOS)
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        return (screen?.potentialEDRHeadroom ?? 1) > 1
        #else
        return (NSScreen.main?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1
        #endif
    }

    /// The "Lower quality" suggestion: end without resting, then reconnect one preset lower.
    /// Only for this session; Settings stay as they are.
    func lowerQuality() {
        guard let session, let lower = (sessionOverride ?? settings).loweredForLoss() else { return }
        let console = session.console
        endSession(rest: false)
        sessionOverride = lower
        startSession(with: console, override: lower)
        toast = nil
    }

    /// Settings of the running session when "Lower quality" replaced them.
    @ObservationIgnored private(set) var sessionOverride: StreamSettings?

    private func applyControllerSettings() {
        controllers.hapticsEnabled = settings.haptics
        controllers.adaptiveTriggersEnabled = settings.adaptiveTriggers
        controllers.pauseOnDrop = settings.pauseInputOnControllerDrop
        controllers.chord = settings.menuShortcut.buttons
    }

    /// Ends cleanly. `rest`: nil follows Settings ("Rest PS5 when I finish"), true/false overrides.
    func endSession(rest: Bool? = nil) {
        graceTask?.cancel()
        graceTask = nil
        defaults.set(false, forKey: Self.uncleanKey)
        controllers.setTouchState(ControllerState())
        controllers.clearTriggers()
        controllers.keyboardTyping = false
        session?.cancel(restConsole: rest ?? settings.restConsoleWhenDone)
        session = nil
        sessionOverride = nil
    }

    // MARK: Leaving the app with a session running

    private static let uncleanKey = "sessionNotClosedCleanly"
    @ObservationIgnored private var graceTask: Task<Void, Never>?
    #if os(iOS)
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    #endif

    /// Keep the session for "Keep session when I leave", then end it cleanly (rest, close, sockets) before
    /// iOS suspends us. iOS gives a background task about 30 s, so longer settings are capped there.
    func appDidEnterBackground() {
        #if os(macOS)
        // A minimized or hidden Mac window also reports .background, but the Mac never suspends us:
        // keep streaming instead of ending the session after the grace period.
        return
        #else
        guard let session, graceTask == nil else { return }
        var budget: Duration?
        #if os(iOS)
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Keep stream") { [weak self] in
            MainActor.assumeIsolated { self?.finishInBackground(endTaskAfter: .zero) }
        }
        let remaining = UIApplication.shared.backgroundTimeRemaining
        budget = .seconds(remaining.isFinite && remaining < 600 ? remaining : 30)
        #endif
        let delay = SessionLifecycle.teardownDelay(grace: settings.keepSession.duration, backgroundBudget: budget)
        print("[psstream] background: ending in \(delay) unless back sooner")
        session.setBackgrounded(true)
        controllers.clearTriggers()
        graceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.finishInBackground(endTaskAfter: SessionLifecycle.teardownReserve - .seconds(1))
        }
        #endif
    }

    /// Back in time: cancel the teardown and resume (keyframe request inside setBackgrounded).
    func appWillEnterForeground() {
        guard graceTask != nil else { return }
        graceTask?.cancel()
        graceTask = nil
        session?.setBackgrounded(false)
        print("[psstream] foreground: session kept")
        #if os(iOS)
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
        #endif
    }

    private func finishInBackground(endTaskAfter wait: Duration) {
        print("[psstream] grace over: ending session")
        if session != nil { endSession() }
        #if os(iOS)
        let task = backgroundTask
        backgroundTask = .invalid
        guard task != .invalid else { return }
        if wait == .zero { UIApplication.shared.endBackgroundTask(task); return }
        Task { try? await Task.sleep(for: wait); UIApplication.shared.endBackgroundTask(task) }
        #endif
    }

    enum SaveResult: Equatable { case saved, duplicate }

    @discardableResult
    func addManual(address: HostAddress, name: String, vpnMode: Bool) -> SaveResult {
        switch library.addManual(address: address, name: name, vpnMode: vpnMode) {
        case .added: return .saved
        case .duplicate: return .duplicate
        }
    }

    @discardableResult
    func updateAddress(_ console: Console, to address: HostAddress, name: String, vpnMode: Bool) -> SaveResult {
        var ok = true
        mutate(console.id) { lib in
            ok = lib.setAddress(console.id, to: address, vpnMode: vpnMode)
            if ok { lib.rename(console.id, to: name.isEmpty ? address.value : name) }
        }
        return ok ? .saved : .duplicate
    }

    func rename(_ console: Console, to name: String) {
        mutate(console.id) { $0.rename(console.id, to: name) }
    }

    func setAwayMode(_ console: Console, _ mode: AutoSwitch) {
        mutate(console.id) { $0.setAwayMode(console.id, mode) }
    }

    /// Saves the edited touch layout for the console being played.
    func saveTouchLayout(_ layout: TouchLayout, for console: Console) {
        session?.touchLayout = layout
        mutate(console.id) { $0.setTouchLayout(console.id, layout) }
    }

    func markPaired(_ console: Console) {
        mutate(console.id) { $0.markPaired(console.id) }
    }

    // MARK: Pairing and wake (S-011 pairing.md)

    /// The PSN account ID as typed. Lives in the Keychain, not in settings.
    var psnAccountIDText: String? {
        didSet {
            // Only real edits write; loading at launch must never rewrite (or, on a failed read, delete) it.
            if !loadingAccountID, psnAccountIDText != oldValue { AccountIDStore.save(psnAccountIDText) }
        }
    }
    @ObservationIgnored private var loadingAccountID = false

    var psnAccountID: UInt64? { psnAccountIDText.flatMap(PSNAccountID.parse) }

    /// Earlier builds saved the account ID in UserDefaults (inside StreamSettings). Move it once.
    private func migrateAccountID() {
        loadingAccountID = true
        defer { loadingAccountID = false }
        if let legacy = settings.psnAccountID {
            if AccountIDStore.load() != nil || AccountIDStore.save(legacy) { settings.psnAccountID = nil }
        }
        psnAccountIDText = AccountIDStore.load() ?? settings.psnAccountID  // legacy value if the Keychain refused it
    }

    /// Real PIN registration. Stores the secrets in the Keychain and marks the console paired.
    func pair(_ console: Console, pin: String) async -> RegistrationError? {
        guard let accountID = psnAccountID, let pinValue = UInt32(pin) else { return .console(reason: 0x8010_8B02) }
        do {
            let result = try await Registrar.register(host: console.address.value, pin: pinValue, accountID: accountID)
            try? ConsoleSecrets.save(result, for: console.id)
            guard ConsoleSecrets.load(for: console.id) != nil else { return .network("couldn't save to Keychain") }
            markPaired(console)
            return nil
        } catch {
            return error
        }
    }

    /// WAKEUP, then search until the console answers awake. 20 s like the connect screen's Waking step (UX_SPEC §3.5).
    /// True once it's awake. Marks it ready in the library.
    func wakeAndWait(_ console: Console) async -> Bool {
        guard let credential = ConsoleSecrets.load(for: console.id)?.wakeCredential else { return false }
        let start = ContinuousClock.now
        var awake = false
        do {
            try await Registrar.wake(host: console.address.value, credential: credential)
            while !awake, !Task.isCancelled, ContinuousClock.now - start < ConnectStep.waking.timeout {
                let found = try await discovery.scan(timeout: .seconds(2), targets: [console.address])
                awake = found.contains { $0.address == console.address && !$0.isResting }
            }
        } catch {}
        if awake {
            library.setReachability(console.id, .ready)
            print("[psstream] \(console.name) is awake")
        }
        return awake
    }

    /// Wake from the card menu (toast progress), optionally connecting afterwards.
    func wake(_ console: Console, thenConnect: Bool = false) {
        guard wakingConsoleID == nil else { return }
        guard ConsoleSecrets.load(for: console.id)?.wakeCredential != nil else {
            pairingConsole = console
            return
        }
        wakingConsoleID = console.id
        toast = Toast(title: "Waking \(console.name)…", systemImage: "power", duration: .seconds(20))
        Task { [weak self] in
            guard let self else { return }
            let awake = await self.wakeAndWait(console)
            self.wakingConsoleID = nil
            if awake {
                if thenConnect, let updated = self.console(withID: console.id) {
                    self.toast = nil
                    self.startSession(with: updated)
                } else {
                    self.toast = Toast(title: "\(console.name) is awake", systemImage: "checkmark")
                }
            } else {
                self.toast = Toast(
                    title: "\(console.name) didn't wake up",
                    detail: "Check Settings › System › Power Saving › Features Available in Rest Mode.",
                    systemImage: "exclamationmark.triangle",
                    duration: .seconds(5)
                )
            }
        }
    }

    /// "Console seems to have moved to X. Use new address?" answered.
    func resolveSuggestedAddress(_ console: Console, accept: Bool) {
        if accept {
            if !library.acceptSuggestedAddress(console.id) {
                toast = Toast(title: "Another console already uses that address", systemImage: "exclamationmark.triangle")
            }
        } else {
            library.dismissSuggestedAddress(console.id)
        }
    }

    func forget(_ console: Console) {
        mutate(console.id) { $0.remove(console.id) }
        ConsoleSecrets.delete(for: console.id)
    }

    // MARK: Discovery

    /// One scan. Shows "Looking for consoles…" while it runs (UX_SPEC §3.2, 10 s).
    /// Broadcasts and also probes every saved console directly (docs/protocol/discovery.md).
    /// A scan that fails outright (no socket) changes nothing rather than marking everything offline.
    func scan() {
        scanTask?.cancel()
        isScanning = true
        let targets = library.consoles.map(\.address)
        scanTask = Task { [weak self, discovery] in
            let found = try? await discovery.scan(timeout: .seconds(10), targets: targets)
            guard !Task.isCancelled, let self else { return }
            if let found {
                // Never move the console being paired to a new address mid-pairing.
                let report = self.library.merge(scan: found, protecting: Set([self.pairingConsole?.id].compactMap { $0 }))
                if !report.conflictingHostIDs.isEmpty {
                    print("[psstream] discovery: one console ID answered from several addresses, ignored for address updates")
                    self.toast = Toast(
                        title: "Two devices claim to be the same console",
                        detail: "PSSTream kept the saved address.",
                        systemImage: "exclamationmark.triangle",
                        duration: .seconds(5)
                    )
                }
            }
            self.isScanning = false
        }
    }

    /// Triggers the system Local Network prompt (iOS asks the first time we touch the LAN)
    /// and records the answer so the Consoles screen can show the banner (UX_SPEC §3.1).
    func checkLocalNetwork() {
        guard localNetwork != .checking else { return }
        localNetwork = .checking
        Task { [weak self] in
            let status = await LocalNetworkProbe().run()
            self?.localNetwork = status
        }
    }

    // MARK: Persistence

    private enum Keys {
        static let onboarded = "hasOnboarded"
        static let settings = "streamSettings"
        static let askedTouchControls = "askedTouchControls"
    }

    nonisolated static var defaultLibraryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PSSTream", isDirectory: true).appendingPathComponent("consoles.json")
    }

    private func persistSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Keys.settings)
        }
    }

    private func persistLibrary() {
        do {
            try FileManager.default.createDirectory(at: libraryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(library)
            try data.write(to: libraryURL, options: [.atomic])
        } catch {
            // Losing a save is not worth interrupting play for; next change retries.
        }
    }

    nonisolated private static func makeSamples() -> [Console] {
        [
            Console(name: "Living room", model: .ps5, address: HostAddress("192.168.1.20")!),
            Console(name: "Bedroom", model: .ps5, address: HostAddress("192.168.1.21")!, reachability: .resting),
            Console(name: "Study", model: .ps5, address: HostAddress("192.168.1.22")!, isPaired: false),
            Console(name: "Mum's place", model: .ps5, address: HostAddress("100.84.12.7")!, isManual: true, vpnMode: true),
            Console(
                name: "Old console", model: .ps4, address: HostAddress("192.168.1.30")!,
                reachability: .unreachable(lastSeen: Date().addingTimeInterval(-2 * 3600))
            ),
        ]
    }

    // MARK: Debug

    #if DEBUG
    /// Jump straight to a screen for screenshots and UI review, e.g. `-screen pair`.
    /// Screens: first, consoles, empty, denied, add, edit, pair, connect, stream, menu, reconnecting, settings.
    private func applyDebugLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        // `-autoconnect`: start a real session with the first paired console (live testing over devicectl --console).
        if args.contains("-autoconnect"), let console = library.consoles.first(where: { $0.isPaired }) {
            hasOnboarded = true
            wake(console, thenConnect: true) // returns at once if it's already awake
            // `-autostop N`: end the session cleanly after N seconds, so a timed test never leaves the console half-open.
            if let i = args.firstIndex(of: "-autostop"), i + 1 < args.count, let seconds = Double(args[i + 1]) {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    print("[psstream] autostop")
                    self?.endSession()
                }
            }
            return
        }
        guard let i = args.firstIndex(of: "-screen"), i + 1 < args.count else { return }
        let screen = args[i + 1]
        hasOnboarded = screen != "first"
        showSamples = screen != "empty" && screen != "denied"
        switch screen {
        case "denied":
            localNetwork = .denied
        case "add":
            showingAdd = true
        case "edit":
            editingConsole = samples.consoles.first { $0.isManual }
        case "pair":
            pairingConsole = samples.consoles.first { !$0.isPaired }
        case "connect":
            if let resting = samples.consoles.first(where: { $0.reachability == .resting }) {
                startSession(with: resting, slowForReview: true)
            }
        case "stream", "menu", "reconnecting":
            if let first = samples.consoles.first { startSession(with: first) }
        case "settings":
            showingSettings = true
        default:
            break
        }
    }

    var debugScreen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-screen"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    var debugOpenMenu: Bool { debugScreen == "menu" }

    /// True while a debug `-screen` launch is in control, so real scans don't overwrite it.
    var isDebugScreenLaunch: Bool { debugScreen != nil }
    #endif
}
