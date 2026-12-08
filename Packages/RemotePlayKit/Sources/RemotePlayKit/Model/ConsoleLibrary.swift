import Foundation

/// The consoles the user keeps: manual ones plus discovered ones they've paired or renamed.
/// Pure value type so it can be tested and saved as JSON.
public struct ConsoleLibrary: Sendable, Equatable, Codable {
    public private(set) var consoles: [Console]
    public var lastPlayedID: Console.ID?

    public init(consoles: [Console] = [], lastPlayedID: Console.ID? = nil) {
        self.consoles = consoles
        self.lastPlayedID = lastPlayedID
    }

    public enum AddResult: Equatable, Sendable {
        case added(Console.ID)
        /// The address is already in the library; nothing was added.
        case duplicate(Console.ID)
    }

    /// Adds a manual console. The same address twice is a duplicate, not a second card.
    @discardableResult
    public mutating func addManual(address: HostAddress, name: String, vpnMode: Bool, model: ConsoleModel = .ps5) -> AddResult {
        if let existing = consoles.first(where: { $0.address == address }) {
            return .duplicate(existing.id)
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let console = Console(
            name: trimmed.isEmpty ? address.value : trimmed,
            model: model,
            address: address,
            isManual: true,
            isPaired: false,
            vpnMode: vpnMode,
            reachability: .ready
        )
        consoles.append(console)
        return .added(console.id)
    }

    public mutating func rename(_ id: Console.ID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) { $0.name = trimmed }
    }

    /// Changing a manual console's address. Fails (returns false) if another console already has it.
    @discardableResult
    public mutating func setAddress(_ id: Console.ID, to address: HostAddress, vpnMode: Bool) -> Bool {
        if consoles.contains(where: { $0.address == address && $0.id != id }) { return false }
        update(id) {
            $0.address = address
            $0.vpnMode = vpnMode
        }
        return true
    }

    public mutating func setAwayMode(_ id: Console.ID, _ mode: AutoSwitch) {
        update(id) { $0.awayMode = mode }
    }

    /// Nil or a default layout clears it.
    public mutating func setTouchLayout(_ id: Console.ID, _ layout: TouchLayout?) {
        update(id) { $0.touchLayout = layout?.isDefault == false ? layout : nil }
    }

    public mutating func markPaired(_ id: Console.ID, _ paired: Bool = true) {
        update(id) { $0.isPaired = paired }
    }

    public mutating func setReachability(_ id: Console.ID, _ reachability: Reachability) {
        update(id) { $0.reachability = reachability }
    }

    public mutating func remove(_ id: Console.ID) {
        consoles.removeAll { $0.id == id }
        if lastPlayedID == id { lastPlayedID = nil }
    }

    /// What a merge noticed that the UI may want to tell the user about.
    public struct MergeReport: Sendable, Equatable {
        /// host-ids that answered from two or more addresses in one scan. Neither address is trusted.
        public var conflictingHostIDs: Set<String> = []
        /// Consoles that got a new `suggestedAddress` in this merge.
        public var suggestions: [Console.ID] = []
    }

    /// Folds a discovery scan in. Known consoles are matched by `hostID` first (survives a DHCP address
    /// change, so two consoles swapping addresses keep their identities), then by address for a host-id no
    /// saved console has. An unlocked console only moves onto a saved address that console is leaving in
    /// this scan. New ones are appended unpaired. Every saved console is
    /// probed directly, so any that didn't answer go offline.
    ///
    /// Discovery replies are unauthenticated, so a reply never moves a paired console, a manual one,
    /// or one in `protecting` (e.g. mid-pairing) to a new address: it records `suggestedAddress` for
    /// the user to confirm. If one host-id answers from two addresses, neither is used for a move.
    @discardableResult
    public mutating func merge(scan: [DiscoveredConsole], protecting: Set<Console.ID> = [], at date: Date = Date()) -> MergeReport {
        var report = MergeReport()
        var addressesByHostID: [String: Set<HostAddress>] = [:]
        for found in scan { addressesByHostID[found.hostID, default: []].insert(found.address) }
        report.conflictingHostIDs = Set(addressesByHostID.filter { $0.value.count > 1 }.keys)

        // Where each unconflicted host-id answered from, to tell a console that is moving away this scan.
        var answeredAt: [String: HostAddress] = [:]
        for (hostID, addresses) in addressesByHostID where addresses.count == 1 { answeredAt[hostID] = addresses.first }
        /// The console's host-id answered from another address (it moved, or its move is blocked).
        func answeredElsewhere(_ c: Console) -> Bool {
            guard let h = c.hostID, let to = answeredAt[h] else { return false }
            return to != c.address
        }
        /// An unlocked console that will really move this scan, so its current address frees up: its new address
        /// is free, or held by a console that is itself leaving (a chain, or a swap cycle).
        func isLeaving(_ c: Console, visited: Set<Console.ID> = []) -> Bool {
            let locked = c.isPaired || c.isManual || protecting.contains(c.id)
            guard answeredElsewhere(c), !locked, let to = c.hostID.flatMap({ answeredAt[$0] }) else { return false }
            guard !visited.contains(c.id) else { return true }  // a swap cycle: everyone in it moves
            guard let holder = consoles.first(where: { $0.address == to }) else { return true }
            return isLeaving(holder, visited: visited.union([c.id]))
        }

        var seen = Set<Console.ID>()
        for found in scan {
            let reachability: Reachability = found.isResting ? .resting : .ready
            let conflicted = report.conflictingHostIDs.contains(found.hostID)
            let atAddress = consoles.firstIndex { $0.address == found.address }
            // Host-id first: an address only says who answered when no saved console claims that host-id,
            // so a DHCP swap between two consoles can't swap their identities.
            if let i = atAddress, consoles[i].hostID == found.hostID {
                // Same console at the same address: just news.
                consoles[i].reachability = reachability
                consoles[i].model = found.model
                consoles[i].suggestedAddress = nil
                seen.insert(consoles[i].id)
            } else if let i = consoles.firstIndex(where: { $0.hostID == found.hostID }) {
                // Same host-id at a different address: it moved, or something is pretending to be it.
                guard !conflicted else { continue }
                let locked = consoles[i].isPaired || consoles[i].isManual || protecting.contains(consoles[i].id)
                if locked {
                    if consoles[i].suggestedAddress != found.address {
                        consoles[i].suggestedAddress = found.address
                        report.suggestions.append(consoles[i].id)
                    }
                } else {
                    // Never land on another console's address, unless that one is moving away in this scan.
                    if let j = atAddress, !isLeaving(consoles[j]) { continue }
                    consoles[i].address = found.address
                    consoles[i].reachability = reachability
                    consoles[i].model = found.model
                    seen.insert(consoles[i].id)
                }
            } else if let i = atAddress, !isLeaving(consoles[i]) {
                // A host-id no saved console has, at a saved address. A paired (or protected) console that knows
                // its host-id keeps it: another device took the address (DHCP swap, impostor). So does one whose
                // host-id answered elsewhere but couldn't move there yet.
                if answeredElsewhere(consoles[i]) { continue }
                let locked = consoles[i].isPaired || protecting.contains(consoles[i].id)
                guard consoles[i].hostID == nil || !locked else { continue }
                consoles[i].reachability = reachability
                consoles[i].model = found.model
                consoles[i].suggestedAddress = nil
                if !conflicted { consoles[i].hostID = found.hostID }
                seen.insert(consoles[i].id)
            } else {
                let console = Console(
                    name: found.name,
                    model: found.model,
                    address: found.address,
                    isManual: false,
                    isPaired: false,
                    reachability: reachability,
                    hostID: conflicted ? nil : found.hostID
                )
                consoles.append(console)
                seen.insert(console.id)
            }
        }
        for i in consoles.indices where !seen.contains(consoles[i].id) {
            if case .unreachable = consoles[i].reachability { continue }
            consoles[i].reachability = .unreachable(lastSeen: date)
        }
        return report
    }

    /// The user confirmed "Use new address?". False if there is no suggestion or another console has it.
    @discardableResult
    public mutating func acceptSuggestedAddress(_ id: Console.ID) -> Bool {
        guard let console = console(id), let address = console.suggestedAddress else { return false }
        guard setAddress(id, to: address, vpnMode: console.vpnMode) else { return false }
        update(id) {
            $0.suggestedAddress = nil
            $0.reachability = .ready
        }
        return true
    }

    public mutating func dismissSuggestedAddress(_ id: Console.ID) {
        update(id) { $0.suggestedAddress = nil }
    }

    public func console(_ id: Console.ID) -> Console? {
        consoles.first { $0.id == id }
    }

    private mutating func update(_ id: Console.ID, _ change: (inout Console) -> Void) {
        guard let i = consoles.firstIndex(where: { $0.id == id }) else { return }
        change(&consoles[i])
    }
}
