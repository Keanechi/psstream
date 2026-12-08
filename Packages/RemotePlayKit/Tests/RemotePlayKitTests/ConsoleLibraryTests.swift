import Testing
import Foundation
@testable import RemotePlayKit

@Suite("Console library: saved consoles and discovery merge")
struct ConsoleLibraryTests {
    private let home = HostAddress("192.168.1.20")!
    private let remote = HostAddress("100.84.12.7")!

    @Test func addingSameAddressTwiceIsDuplicate() {
        var lib = ConsoleLibrary()
        guard case .added(let id) = lib.addManual(address: remote, name: "Mum's", vpnMode: true) else {
            Issue.record("expected added"); return
        }
        #expect(lib.addManual(address: remote, name: "Again", vpnMode: true) == .duplicate(id))
        #expect(lib.consoles.count == 1)
    }

    @Test func emptyNameFallsBackToAddress() {
        var lib = ConsoleLibrary()
        lib.addManual(address: remote, name: "   ", vpnMode: true)
        #expect(lib.consoles.first?.name == "100.84.12.7")
        #expect(lib.consoles.first?.badge == .pair) // manual consoles start unpaired
    }

    @Test func roundTripsThroughJSON() throws {
        var lib = ConsoleLibrary()
        lib.addManual(address: remote, name: "Mum's", vpnMode: true)
        lib.lastPlayedID = lib.consoles.first?.id
        lib.setReachability(lib.consoles[0].id, .unreachable(lastSeen: Date(timeIntervalSince1970: 1_700_000_000)))
        let data = try JSONEncoder().encode(lib)
        let back = try JSONDecoder().decode(ConsoleLibrary.self, from: data)
        #expect(back == lib)
    }

    @Test func editAddressRejectsCollision() {
        var lib = ConsoleLibrary()
        lib.addManual(address: remote, name: "A", vpnMode: true)
        lib.addManual(address: home, name: "B", vpnMode: false)
        let a = lib.consoles[0].id
        #expect(lib.setAddress(a, to: home, vpnMode: false) == false)
        #expect(lib.setAddress(a, to: HostAddress("100.90.0.1")!, vpnMode: true) == true)
        #expect(lib.console(a)?.address.value == "100.90.0.1")
    }

    @Test func removeClearsLastPlayed() {
        var lib = ConsoleLibrary()
        lib.addManual(address: remote, name: "A", vpnMode: true)
        let id = lib.consoles[0].id
        lib.lastPlayedID = id
        lib.remove(id)
        #expect(lib.lastPlayedID == nil)
        #expect(lib.consoles.isEmpty)
    }

    @Test func mergeAddsNewUnpairedAndUpdatesKnown() {
        var lib = ConsoleLibrary()
        let found = DiscoveredConsole(hostID: "x", name: "Living room", model: .ps5, address: home, isResting: true)
        lib.merge(scan: [found])
        #expect(lib.consoles.count == 1)
        #expect(lib.consoles[0].badge == .pair)
        lib.markPaired(lib.consoles[0].id)
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "Living room", model: .ps5, address: home, isResting: false)])
        #expect(lib.consoles.count == 1)
        #expect(lib.consoles[0].badge == .ready)
    }

    @Test func mergeMarksEveryConsoleThatDidNotAnswerOffline() {
        var lib = ConsoleLibrary()
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: home, isResting: false)])
        lib.addManual(address: remote, name: "Mum's", vpnMode: true)
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        lib.merge(scan: [], at: when)
        #expect(lib.consoles.first { $0.address == home }?.reachability == .unreachable(lastSeen: when))
        #expect(lib.consoles.first { $0.address == remote }?.reachability == .unreachable(lastSeen: when))
    }

    @Test func mergeUpdatesManualConsoleAndStoresHostID() {
        var lib = ConsoleLibrary()
        lib.addManual(address: home, name: "Mine", vpnMode: false)
        lib.merge(scan: [DiscoveredConsole(hostID: "0A1B2C3D4E5F", name: "Example-PS5", model: .ps5, address: home, isResting: true)])
        #expect(lib.consoles.count == 1)
        #expect(lib.consoles[0].name == "Mine")
        #expect(lib.consoles[0].hostID == "0A1B2C3D4E5F")
        #expect(lib.consoles[0].reachability == .resting)
    }

    @Test func mergeFollowsDiscoveredConsoleToNewAddressByHostID() {
        var lib = ConsoleLibrary()
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: home, isResting: false)])
        let moved = HostAddress("192.168.1.99")!
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: moved, isResting: false)])
        #expect(lib.consoles.count == 1)
        #expect(lib.consoles[0].address == moved)
    }

    @Test func pairedConsoleIsNotMovedByDiscoveryButGetsSuggestion() {
        var lib = ConsoleLibrary()
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: home, isResting: false)])
        let id = lib.consoles[0].id
        lib.markPaired(id)
        let moved = HostAddress("192.168.1.99")!
        let report = lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: moved, isResting: false)])
        #expect(lib.consoles.count == 1)
        #expect(lib.consoles[0].address == home)
        #expect(lib.consoles[0].suggestedAddress == moved)
        #expect(report.suggestions == [id])
        // The same suggestion again isn't reported twice.
        let again = lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: moved, isResting: false)])
        #expect(again.suggestions.isEmpty)
        let accepted = lib.acceptSuggestedAddress(id)
        #expect(accepted)
        #expect(lib.consoles[0].address == moved)
        #expect(lib.consoles[0].suggestedAddress == nil)
        #expect(lib.consoles[0].reachability == .ready)
    }

    @Test func consoleBeingPairedIsProtected() {
        var lib = ConsoleLibrary()
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: home, isResting: false)])
        let id = lib.consoles[0].id
        let moved = HostAddress("192.168.1.99")!
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: moved, isResting: false)], protecting: [id])
        #expect(lib.consoles[0].address == home)
        #expect(lib.consoles[0].suggestedAddress == moved)
    }

    @Test func suggestionClearsWhenConsoleAnswersAtItsAddress() {
        var lib = ConsoleLibrary()
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: home, isResting: false)])
        let id = lib.consoles[0].id
        lib.markPaired(id)
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: HostAddress("192.168.1.99")!, isResting: false)])
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: home, isResting: false)])
        #expect(lib.consoles[0].suggestedAddress == nil)
        lib.dismissSuggestedAddress(id)
        let accepted = lib.acceptSuggestedAddress(id)
        #expect(!accepted)
    }

    @Test func twoAddressesClaimingOneHostIDAreIgnored() {
        var lib = ConsoleLibrary()
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: home, isResting: false)])
        let a = HostAddress("192.168.1.98")!, b = HostAddress("192.168.1.99")!
        // Unpaired: would normally follow the host-id, but two claimants means no move.
        let report = lib.merge(scan: [
            DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: a, isResting: false),
            DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: b, isResting: false),
        ])
        #expect(report.conflictingHostIDs == ["x"])
        #expect(lib.consoles.count == 1)
        #expect(lib.consoles[0].address == home)
        #expect(lib.consoles[0].suggestedAddress == nil)
    }

    @Test func pairedConsoleKeepsItsHostIDWhenAnotherAnswersAtItsAddress() {
        var lib = ConsoleLibrary()
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: home, isResting: false)])
        lib.markPaired(lib.consoles[0].id)
        lib.merge(scan: [DiscoveredConsole(hostID: "evil", name: "LR", model: .ps5, address: home, isResting: false)])
        #expect(lib.consoles[0].hostID == "x")
    }

    @Test func pairedConsolesSwappingAddressesAreNotMarkedReady() {
        var lib = ConsoleLibrary()
        let a = HostAddress("192.168.1.10")!, b = HostAddress("192.168.1.11")!
        lib.merge(scan: [
            DiscoveredConsole(hostID: "X", name: "A", model: .ps5, address: a, isResting: false),
            DiscoveredConsole(hostID: "Y", name: "B", model: .ps5, address: b, isResting: false),
        ])
        for c in lib.consoles { lib.markPaired(c.id) }
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        lib.merge(
            scan: [
                DiscoveredConsole(hostID: "Y", name: "B", model: .ps5, address: a, isResting: false),
                DiscoveredConsole(hostID: "X", name: "A", model: .ps5, address: b, isResting: false),
            ], at: when)
        #expect(lib.consoles.count == 2)
        let consoleA = lib.consoles.first { $0.hostID == "X" }
        let consoleB = lib.consoles.first { $0.hostID == "Y" }
        #expect(consoleA?.address == a && consoleA?.suggestedAddress == b)
        #expect(consoleB?.address == b && consoleB?.suggestedAddress == a)
        #expect(consoleA?.reachability == .unreachable(lastSeen: when))
        // Another device answering at A's old address doesn't clear A's suggestion either.
        lib.merge(scan: [DiscoveredConsole(hostID: "Z", name: "TV", model: .ps5, address: a, isResting: false)])
        #expect(lib.consoles.first { $0.hostID == "X" }?.suggestedAddress == b)
        #expect(lib.consoles.count == 2)
    }

    @Test func unpairedConsolesSwappingAddressesKeepTheirIdentities() {
        var lib = ConsoleLibrary()
        let a = HostAddress("192.168.1.10")!
        let b = HostAddress("192.168.1.11")!
        func den(_ at: HostAddress) -> DiscoveredConsole {
            DiscoveredConsole(hostID: "A", name: "Den", model: .ps5, address: at, isResting: false)
        }
        func lounge(_ at: HostAddress) -> DiscoveredConsole {
            DiscoveredConsole(hostID: "B", name: "Lounge", model: .ps4, address: at, isResting: false)
        }
        lib.merge(scan: [den(a), lounge(b)])
        lib.merge(scan: [den(b), lounge(a)])
        #expect(lib.consoles.count == 2)
        let d = lib.consoles.first { $0.name == "Den" }
        let l = lib.consoles.first { $0.name == "Lounge" }
        #expect(d?.hostID == "A" && d?.address == b && d?.reachability == .ready)
        #expect(l?.hostID == "B" && l?.address == a && l?.reachability == .ready)
    }

    @Test func unpairedConsoleDoesNotMoveOntoAPairedConsolesAddress() {
        var lib = ConsoleLibrary()
        let a = HostAddress("192.168.1.10")!
        let b = HostAddress("192.168.1.11")!
        let paired = DiscoveredConsole(hostID: "P", name: "Paired", model: .ps5, address: a, isResting: false)
        let other = DiscoveredConsole(hostID: "U", name: "Other", model: .ps5, address: b, isResting: false)
        lib.merge(scan: [paired, other])
        lib.markPaired(lib.consoles[0].id)
        var moved = other
        moved.address = a
        lib.merge(scan: [moved])
        #expect(lib.consoles.filter { $0.address == a }.count == 1)
        #expect(lib.consoles.first { $0.hostID == "P" }?.address == a)
        #expect(lib.consoles.first { $0.hostID == "U" }?.address == b)
    }

    @Test func blockedMoveNeverLeavesTwoConsolesOnOneAddress() {
        let a = HostAddress("192.168.1.10")!
        let b = HostAddress("192.168.1.11")!
        let p = HostAddress("192.168.1.12")!
        func found(_ id: String, _ at: HostAddress) -> DiscoveredConsole {
            DiscoveredConsole(hostID: id, name: id, model: .ps5, address: at, isResting: false)
        }
        // A wants P's address (blocked), so B can't take A's.
        var lib = ConsoleLibrary()
        lib.merge(scan: [found("A", a), found("B", b), found("P", p)])
        lib.markPaired(lib.consoles[2].id)
        lib.merge(scan: [found("B", a), found("A", p), found("P", p)])
        #expect(Set(lib.consoles.map(\.address)).count == lib.consoles.count)
        #expect(lib.consoles.first { $0.hostID == "A" }?.address == a)
        // A new device at A's address while A's move is blocked: no duplicate, and A keeps its host-id.
        var lib2 = ConsoleLibrary()
        lib2.merge(scan: [found("A", a), found("P", p)])
        lib2.markPaired(lib2.consoles[1].id)
        lib2.merge(scan: [found("X", a), found("A", p), found("P", p)])
        #expect(Set(lib2.consoles.map(\.address)).count == lib2.consoles.count)
        #expect(lib2.consoles.first { $0.address == a }?.hostID == "A")
    }

    @Test func manualConsoleNeverCountsAsLeaving() {
        let m = HostAddress("192.168.1.10")!
        let elsewhere = HostAddress("192.168.1.20")!
        var lib = ConsoleLibrary()
        lib.addManual(address: m, name: "Mine", vpnMode: false)
        lib.merge(scan: [DiscoveredConsole(hostID: "M", name: "M", model: .ps5, address: m, isResting: false)])
        lib.merge(scan: [
            DiscoveredConsole(hostID: "M", name: "M", model: .ps5, address: elsewhere, isResting: false),
            DiscoveredConsole(hostID: "U", name: "U", model: .ps5, address: m, isResting: false),
        ])
        #expect(lib.consoles.first { $0.isManual }?.address == m)
        #expect(lib.consoles.first { $0.isManual }?.suggestedAddress == elsewhere)
        #expect(lib.consoles.filter { $0.address == m }.count == 1)
    }

    @Test func manualConsoleIsNotMovedByHostID() {
        var lib = ConsoleLibrary()
        lib.addManual(address: home, name: "Mine", vpnMode: false)
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: home, isResting: false)])
        let moved = HostAddress("192.168.1.99")!
        lib.merge(scan: [DiscoveredConsole(hostID: "x", name: "LR", model: .ps5, address: moved, isResting: false)])
        #expect(lib.consoles[0].address == home)
        #expect(lib.consoles[0].suggestedAddress == moved)
    }

    @Test func decodesConsolesSavedBeforeHostID() throws {
        var lib = ConsoleLibrary()
        lib.addManual(address: home, name: "Mine", vpnMode: false)
        let json = String(decoding: try JSONEncoder().encode(lib), as: UTF8.self)
        #expect(!json.contains("hostID"))
        let back = try JSONDecoder().decode(ConsoleLibrary.self, from: Data(json.utf8))
        #expect(back.consoles[0].hostID == nil)
    }

    @Test func unavailableDiscoveryFindsNothing() async throws {
        let found = try await UnavailableDiscovery().scan(timeout: .milliseconds(10), targets: [])
        #expect(found.isEmpty)
    }
}
