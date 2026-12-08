import SwiftUI
import RemotePlayKit

/// UX_SPEC §3.3. Validates as you type; Tailscale addresses switch VPN mode on.
/// Pass `editing` to change a manual console's address instead of adding one.
struct AddConsoleSheet: View {
    var editing: Console? = nil

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var addressText = ""
    @State private var name = ""
    @State private var vpnMode = false
    @State private var vpnTouched = false
    @State private var showAdvanced = false
    @State private var duplicate = false
    @State private var didPrefill = false
    @FocusState private var focus: Field?

    private enum Field { case address, name }

    private var validation: HostAddress.Validation { HostAddress.validate(addressText) }

    private var validAddress: HostAddress? {
        if case .valid(let address) = validation { return address }
        return nil
    }

    private var isTailscale: Bool { validAddress?.isLikelyTailscale ?? false }

    /// Show the hint for addresses that can never be valid, and for unfinished ones once the field loses focus.
    private var showHint: Bool {
        if duplicate { return false }
        return switch validation {
        case .invalid: true
        case .incomplete: focus != .address
        case .empty, .valid: false
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: "Address")
                        field {
                            TextField("192.168.1.20 or console.tailnet.ts.net", text: $addressText)
                                .focused($focus, equals: .address)
                                .submitLabel(.next)
                                .onSubmit { focus = .name }
                                #if os(iOS)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                #endif
                                .autocorrectionDisabled()
                                .accessibilityLabel("Address")
                        }
                        if duplicate {
                            Text("You already have a console at this address.")
                                .font(.footnote)
                                .foregroundStyle(Palette.danger)
                                .transition(.opacity)
                        } else if showHint {
                            Text("That doesn't look like an address. Try 192.168.1.20.")
                                .font(.footnote)
                                .foregroundStyle(Palette.danger)
                                .transition(.opacity)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: "Name (optional)")
                        field {
                            TextField("Living room", text: $name)
                                .focused($focus, equals: .name)
                                .submitLabel(.done)
                                .onSubmit(add)
                                .accessibilityLabel("Name")
                        }
                    }

                    if isTailscale {
                        VStack(alignment: .leading, spacing: 12) {
                            Label {
                                Text("Looks like Tailscale. VPN mode is on for this console, so packets stay small enough to get through.")
                                    .font(.subheadline)
                                    .foregroundStyle(Palette.textPrimary)
                            } icon: {
                                Image(systemName: "lock.shield")
                                    .foregroundStyle(Palette.remote)
                            }
                            Toggle("VPN mode", isOn: vpnBinding)
                        }
                        .padding(14)
                        .background(Palette.remote.opacity(0.1), in: .rect(cornerRadius: Metrics.buttonRadius, style: .continuous))
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    } else if validAddress != nil {
                        DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                            Toggle("VPN mode", isOn: vpnBinding)
                                .padding(.top, 8)
                        }
                        .foregroundStyle(Palette.textPrimary)
                    }

                    Text("Use this for consoles on another network, like over Tailscale. Consoles on your Wi-Fi show up by themselves.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .padding(Metrics.screenMargin)
                .animation(Motion.statusChange, value: showHint)
                .animation(Motion.statusChange, value: duplicate)
                .animation(Motion.gridChange, value: isTailscale)
            }
            // No background: the system sheet is Liquid Glass at partial heights (UX_SPEC 5.4).
            .navigationTitle(editing == nil ? "Add console" : "Edit console")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Add" : "Save", action: add)
                        .disabled(validAddress == nil)
                }
            }
            .onAppear {
                if let editing, !didPrefill {
                    didPrefill = true
                    addressText = editing.address.value
                    name = editing.name == editing.address.value ? "" : editing.name
                    vpnMode = editing.vpnMode
                    vpnTouched = true
                }
                focus = .address
            }
            .onChange(of: addressText) { _, _ in duplicate = false }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    /// VPN mode follows the Tailscale guess until the user flips it themselves.
    private var vpnBinding: Binding<Bool> {
        Binding(
            get: { vpnTouched ? vpnMode : (isTailscale && model.settings.awayMode != .off) },
            set: { vpnTouched = true; vpnMode = $0 }
        )
    }

    private func add() {
        guard let address = validAddress else { return }
        let result: AppModel.SaveResult
        if let editing {
            result = model.updateAddress(editing, to: address, name: name, vpnMode: vpnBinding.wrappedValue)
        } else {
            result = model.addManual(address: address, name: name, vpnMode: vpnBinding.wrappedValue)
        }
        if result == .duplicate {
            duplicate = true
            focus = .address
        } else {
            dismiss()
        }
    }

    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .textFieldStyle(.plain)
            .font(.body)
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(Palette.surface, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 1)
            }
    }
}
