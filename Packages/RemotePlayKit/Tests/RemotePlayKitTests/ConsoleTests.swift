import Testing
import Foundation
@testable import RemotePlayKit

@Suite("Console card behaviour (UX_SPEC 3.2 status table)")
struct ConsoleTests {
    private func console(
        manual: Bool = false,
        paired: Bool = true,
        reachability: Reachability = .ready
    ) -> Console {
        Console(
            name: "Test",
            model: .ps5,
            address: HostAddress("192.168.1.20")!,
            isManual: manual,
            isPaired: paired,
            reachability: reachability
        )
    }

    @Test func readyConnects() {
        let c = console()
        #expect(c.badge == .ready)
        #expect(c.primaryAction == .connect)
        #expect(c.connectSteps == [.connecting, .startingStream])
    }

    @Test func restingWakesInOneTap() {
        let c = console(reachability: .resting)
        #expect(c.badge == .resting)
        #expect(c.primaryAction == .wakeAndConnect)
        #expect(c.connectSteps == [.waking, .connecting, .startingStream])
    }

    @Test func unpairedOpensPair() {
        let c = console(paired: false)
        #expect(c.badge == .pair)
        #expect(c.primaryAction == .pair)
    }

    @Test func offlineWinsOverEverything() {
        let c = console(manual: true, paired: false, reachability: .unreachable(lastSeen: nil))
        #expect(c.badge == .offline)
        #expect(c.primaryAction == .explainOffline)
    }

    @Test func manualReadyShowsRemote() {
        let c = console(manual: true)
        #expect(c.badge == .remote)
        #expect(c.primaryAction == .connect)
    }

    @Test func badgeTitlesMatchSpec() {
        #expect(StatusBadge.allCases.map(\.title) == ["Ready", "Resting", "Pair", "Offline", "Remote"])
    }
}
