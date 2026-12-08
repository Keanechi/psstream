import SwiftUI
import RemotePlayKit
#if os(iOS)
import UIKit
#endif

/// Home screen. UX_SPEC §3.2.
struct ConsolesView: View {
    @Environment(AppModel.self) private var model
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @State private var renaming: Console?
    @State private var renameText = ""
    @State private var forgetting: Console?
    /// Width of the screen area, to choose between stacked and side-by-side layouts.
    @State private var width: CGFloat = 0
    /// Visible height, so the wide layout can sit in the vertical centre instead of the top third.
    @State private var height: CGFloat = 0

    var body: some View {
        @Bindable var model = model

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.localNetwork == .denied {
                    LocalNetworkBanner()
                        .transition(.opacity)
                }
                ForEach(model.consoles.filter { $0.suggestedAddress != nil }) { console in
                    MovedConsoleBanner(console: console)
                        .transition(.opacity)
                }
                if model.consoles.isEmpty && !model.isScanning {
                    EmptyConsolesView()
                } else if model.consoles.isEmpty {
                    // Searching with nothing found yet: show the shape of the screen, not a blank page.
                    SkeletonHome(isWide: isWide)
                        .transition(.opacity)
                } else {
                    if isWide {
                        splitLayout
                    } else {
                        heroFirstLayout
                    }

                    ScanFootnote(isScanning: model.isScanning) { model.showingAdd = true }
                }
            }
            .padding(.horizontal, Metrics.screenMargin)
            .padding(.bottom, 32)
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity)
            .animation(Motion.gridChange, value: model.consoles.map(\.id))
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            width = newSize.width
            height = newSize.height
        }
        .background {
            // The glow is on every layout so iPhone, the open Duo, iPad and Mac feel like one app.
            ZStack(alignment: .top) {
                Palette.bg
                AmbientGlow()
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .bottom) { ToastHost(toast: $model.toast) }
        .navigationTitle("Consoles")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            #if os(iOS)
            if heroFirst {
                // iPhone: controls sit at thumb reach in the system's glass bottom bar.
                ToolbarItemGroup(placement: .bottomBar) {
                    addButton
                    searchButton
                    settingsButton
                }
            } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    addButton
                    settingsButton
                }
            }
            #else
            ToolbarItemGroup(placement: .primaryAction) {
                addButton
                settingsButton
            }
            #endif
        }
        .refreshable { model.scan() }
        .onAppear {
            #if DEBUG
            if model.isDebugScreenLaunch { return }
            #endif
            if model.localNetwork == .unknown { model.checkLocalNetwork() }
            if !model.isScanning { model.scan() }
        }
        .animation(Motion.statusChange, value: model.localNetwork)
        .sheet(isPresented: $model.showingAdd) {
            AddConsoleSheet()
        }
        .sheet(item: $model.editingConsole) { console in
            AddConsoleSheet(editing: console)
        }
        .sheet(item: $model.pairingConsole) { console in
            PairSheet(console: console)
        }
        #if os(iOS)
        .sheet(isPresented: $model.showingSettings) {
            NavigationStack { SettingsView() }
        }
        #endif
        .alert(
            "\(model.offlineConsole?.name ?? "Console") is offline",
            isPresented: Binding(get: { model.offlineConsole != nil }, set: { if !$0 { model.offlineConsole = nil } }),
            presenting: model.offlineConsole
        ) { _ in
            Button("Search again") { model.scan() }
            Button("OK", role: .cancel) {}
        } message: { console in
            Text(offlineMessage(for: console))
        }
        .alert("Rename console", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") { if let c = renaming { model.rename(c, to: renameText) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Forget \(forgetting?.name ?? "console")?",
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            titleVisibility: .visible,
            presenting: forgetting
        ) { console in
            Button("Forget", role: .destructive) { model.forget(console) }
        } message: { _ in
            Text("You'll need to pair again to play on it.")
        }
    }

    /// iPhone (compact width): controls live in the bottom bar.
    private var heroFirst: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    /// UX_SPEC §3.2: hero and console list side by side once there's room (open Duo, iPad, Mac).
    private var isWide: Bool { width >= 720 }

    /// Phone-sized: the last-played console fills the top, the rest are a list.
    @ViewBuilder
    private var heroFirstLayout: some View {
        if let hero = model.heroConsole {
            HeroHeader(console: hero, play: { model.tap(hero) }, actions: { actions(for: hero) })
        }
        consoleList
    }

    /// Wide: the hero on the left, a glass-edged console list on the right, both vertically centred.
    private var splitLayout: some View {
        HStack(alignment: .center, spacing: 40) {
            VStack(alignment: .leading, spacing: 20) {
                if let hero = model.heroConsole {
                    HeroHeader(console: hero, play: { model.tap(hero) }, actions: { actions(for: hero) })
                        .frame(maxWidth: 460, alignment: .leading)
                    HStack(spacing: 8) {
                        SpecChip(text: model.settings.quality.title)
                        SpecChip(text: model.settings.frameRate.title)
                        SpecChip(text: model.settings.codec.title)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            consoleList
                .frame(width: min(400, width * 0.4))
        }
        // Fill the visible height so the hero and list sit centred, not crammed at the top.
        .frame(minHeight: max(520, height - 120))
    }

    @ViewBuilder
    private var consoleList: some View {
        let others = isWide ? model.consoles : model.gridConsoles
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: isWide || model.heroConsole == nil ? "Consoles" : "Other consoles")
                    .padding(.leading, 16)
                VStack(spacing: 0) {
                    ForEach(Array(others.enumerated()), id: \.element.id) { index, console in
                        if index > 0 {
                            Divider().overlay(Palette.hairline).padding(.leading, 16)
                        }
                        ConsoleRow(console: console, isCurrent: isWide && console.id == model.heroConsole?.id) { model.tap(console) }
                            .contextMenu { actions(for: console) }
                            .transition(.opacity)
                    }
                }
                .background(Palette.surface.opacity(0.85))
                .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 1)
                }
            }
        }
    }

    private var addButton: some View {
        Button {
            model.showingAdd = true
        } label: {
            Label("Add console", systemImage: "plus")
        }
    }

    private var searchButton: some View {
        Button {
            model.scan()
        } label: {
            Label("Search again", systemImage: "arrow.clockwise")
        }
        .disabled(model.isScanning)
    }

    private var settingsButton: some View {
        Button {
            #if os(macOS)
            openSettings()
            #else
            model.showingSettings = true
            #endif
        } label: {
            Label("Settings", systemImage: "gearshape")
        }
    }

    @ViewBuilder
    private func actions(for console: Console) -> some View {
        Button {
            renameText = console.name
            renaming = console
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        if console.isManual {
            Button {
                model.editingConsole = console
            } label: {
                Label("Edit address", systemImage: "network")
            }
        }
        Picker(selection: Binding(get: { console.awayMode }, set: { model.setAwayMode(console, $0) })) {
            ForEach(AutoSwitch.allCases) { Text($0.title).tag($0) }
        } label: {
            Label("Away mode", systemImage: "lock.shield")
        }
        .pickerStyle(.menu)
        Button {
            model.wake(console)
        } label: {
            Label("Wake", systemImage: "power")
        }
        .disabled(console.reachability != .resting || model.wakingConsoleID != nil)
        Button {
            model.pairingConsole = console
        } label: {
            Label(console.isPaired ? "Pair again" : "Pair", systemImage: "link")
        }
        Button(role: .destructive) {
            forgetting = console
        } label: {
            Label("Forget", systemImage: "trash")
        }
    }

    private func offlineMessage(for console: Console) -> String {
        if case .unreachable(let lastSeen?) = console.reachability {
            let ago = lastSeen.formatted(.relative(presentation: .named))
            return "We last saw it \(ago). Check it's on and connected to the network."
        }
        return "Check it's on and connected to the network."
    }
}

/// iPhone hero (UX_SPEC §3.2): big console name over the ambient glow, glass Play button.
struct HeroHeader<Actions: View>: View {
    let console: Console
    let play: () -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LAST PLAYED · \(console.model.displayName.uppercased())")
                .font(.footnote.weight(.semibold))
                .tracking(0.4)
                .foregroundStyle(Palette.textSecondary)
            Text(console.name)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            StatusPill(badge: console.badge)
            HStack(spacing: 10) {
                Button(action: play) {
                    Label(playTitle, systemImage: "play.fill")
                }
                .buttonStyle(.primary)
                .accessibilityHint("\(console.name), \(console.badge.title)")

                Menu {
                    actions()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .frame(width: 50, height: 50)
                        .contentShape(Circle())
                        .glassPanel(in: Circle(), interactive: true)
                }
                .accessibilityLabel("More for \(console.name)")
            }
            .padding(.top, 16)
        }
        .padding(.top, 48)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var playTitle: String {
        switch console.primaryAction {
        case .wakeAndConnect: "Wake and play"
        case .pair: "Pair"
        case .connect, .explainOffline: "Play"
        }
    }
}

/// One row in the console list.
struct ConsoleRow: View {
    let console: Console
    /// Wide layout: marks the console shown in the hero.
    var isCurrent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(console.name)
                        .font(.headline)
                        .foregroundStyle(console.badge == .offline ? Palette.textSecondary : Palette.textPrimary)
                        .lineLimit(1)
                    Text(console.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                StatusPill(badge: console.badge)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .background(isCurrent ? Palette.textPrimary.opacity(0.06) : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(console.name), \(console.model.displayName), \(console.badge.title)")
        .accessibilityHint(console.tapHint)
        .accessibilityAddTraits(.isButton)
    }
}

private struct ScanFootnote: View {
    let isScanning: Bool
    let addByAddress: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if isScanning {
                ProgressView().controlSize(.small)
                Text("Looking for consoles on this network…")
            } else {
                Text("Don't see yours?")
                Button("Add by address", action: addByAddress)
                    .foregroundStyle(Palette.accent)
                    .buttonStyle(.pressable)
            }
        }
        .font(.footnote)
        .foregroundStyle(Palette.textSecondary)
        .frame(maxWidth: .infinity, minHeight: Metrics.minTouch)
        .animation(Motion.statusChange, value: isScanning)
    }
}

/// UX_SPEC §3.2 empty state.
private struct EmptyConsolesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 16) {
            AppMark(color: Palette.textSecondary.opacity(0.7))
                .frame(width: 72, height: 72)
            Text("No consoles yet")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Palette.textPrimary)
            Text("Make sure your console is on and connected to the same Wi-Fi as this device.")
                .font(.subheadline)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            VStack(spacing: 8) {
                Button("Search again") { model.scan() }
                    .buttonStyle(.primary)
                Button("Add by address") { model.showingAdd = true }
                    .font(.headline)
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .buttonStyle(.pressable)
            }
            .frame(maxWidth: 360)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }
}

/// UX_SPEC §3.1: shown when Local Network access is off.
private struct LocalNetworkBanner: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PSSTream can't see your network. Turn on Local Network in Settings.")
                .font(.subheadline)
                .foregroundStyle(Palette.textPrimary)
            Button("Open Settings") {
                if let url = settingsURL { openURL(url) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.warning)
            .buttonStyle(.pressable)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warning.opacity(0.12), in: .rect(cornerRadius: Metrics.buttonRadius, style: .continuous))
    }

    private var settingsURL: URL? {
        #if os(iOS)
        URL(string: UIApplication.openSettingsURLString)
        #else
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
        #endif
    }
}

/// A paired (or manual) console answered discovery from a new address. Discovery isn't
/// authenticated, so the user confirms before we connect there.
private struct MovedConsoleBanner: View {
    let console: Console
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(console.name) seems to have moved to \(console.suggestedAddress?.value ?? "a new address"). Use new address?")
                .font(.subheadline)
                .foregroundStyle(Palette.textPrimary)
            Text("Saved address: \(console.address.value). Only say yes if this is your console.")
                .font(.footnote)
                .foregroundStyle(Palette.textSecondary)
            HStack(spacing: 20) {
                Button("Use new address") { model.resolveSuggestedAddress(console, accept: true) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                Button("Keep saved") { model.resolveSuggestedAddress(console, accept: false) }
                    .font(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
            }
            .buttonStyle(.pressable)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.accent.opacity(0.10), in: .rect(cornerRadius: Metrics.buttonRadius, style: .continuous))
    }
}

extension Console {
    /// Model, plus the address for manual consoles and "seen 2 h ago" when offline.
    var subtitle: String {
        var parts = [model.displayName]
        if isManual { parts.append(address.value) }
        if case .unreachable(let lastSeen?) = reachability {
            parts.append("seen \(lastSeen.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))")
        }
        return parts.joined(separator: " · ")
    }

    var tapHint: String {
        switch primaryAction {
        case .connect: "Double-tap to play."
        case .wakeAndConnect: "Double-tap to wake it and play."
        case .pair: "Double-tap to pair."
        case .explainOffline: "Double-tap for help."
        }
    }
}

/// Placeholder layout while the first scan runs (UX_SPEC §3.2). Same shapes as the real screen.
private struct SkeletonHome: View {
    let isWide: Bool

    var body: some View {
        Group {
            if isWide {
                HStack(alignment: .center, spacing: 40) {
                    hero.frame(maxWidth: .infinity, alignment: .leading)
                    rows.frame(width: 360)
                }
                .frame(minHeight: 520, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    hero
                    rows
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Looking for consoles")
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            SkeletonBlock(width: 90, height: 12, radius: 6)
            SkeletonBlock(width: 240, height: 40, radius: 12)
            SkeletonBlock(width: 170, height: 14, radius: 7)
            SkeletonBlock(width: 320, height: 50, radius: 25).padding(.top, 14)
        }
        .padding(.top, 48)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { index in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBlock(width: [120, 90, 140][index], height: 12, radius: 6)
                        SkeletonBlock(width: 70, height: 10, radius: 5)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .frame(height: 60)
            }
        }
        .background(Palette.surface, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}
