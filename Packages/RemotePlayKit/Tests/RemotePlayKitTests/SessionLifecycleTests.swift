import Foundation
import Testing
@testable import RemotePlayKit

@Suite("Session lifecycle: grace period and reconnect")
struct SessionLifecycleTests {
    @Test func offTearsDownNow() {
        #expect(SessionLifecycle.teardownDelay(grace: nil, backgroundBudget: .seconds(30)) == .zero)
    }

    @Test func iOSCapsGraceToBudgetMinusReserve() {
        // 30 s grace, ~29 s of iOS background time left → teardown at 25 s, finished before suspension.
        #expect(SessionLifecycle.teardownDelay(grace: .seconds(30), backgroundBudget: .seconds(29)) == .seconds(25))
        // 5 min grace can't outlive the background task either.
        #expect(SessionLifecycle.teardownDelay(grace: .seconds(300), backgroundBudget: .seconds(30)) == .seconds(26))
        // Short grace fits as is.
        #expect(SessionLifecycle.teardownDelay(grace: .seconds(15), backgroundBudget: .seconds(30)) == .seconds(15))
        // Almost no budget: tear down straight away.
        #expect(SessionLifecycle.teardownDelay(grace: .seconds(30), backgroundBudget: .seconds(2)) == .zero)
    }

    @Test func macOSHonoursFullGrace() {
        #expect(SessionLifecycle.teardownDelay(grace: .seconds(300), backgroundBudget: nil) == .seconds(300))
    }

    @Test func reconnectWindowIsAboutFifteenSeconds() {
        let total = SessionLifecycle.reconnectDelays.reduce(Duration.zero, +)
        #expect(total == .seconds(15))
    }

    @Test func retryableErrors() {
        #expect(SessionLifecycle.isRetryable(RegistrationError.console(reason: 0x8010_8B10)))
        #expect(SessionLifecycle.isRetryable(POSIXError(.ECONNREFUSED)))
        #expect(SessionLifecycle.isRetryable(RegistrationError.network("Connection refused")))
        #expect(!SessionLifecycle.isRetryable(RegistrationError.console(reason: 0x8010_8B09)))
        #expect(!SessionLifecycle.isRetryable(RegistrationError.malformedResponse))
    }

    @Test func keepSessionDefaultAndOldSettings() throws {
        #expect(StreamSettings().keepSession == .s30)
        let old = #"{"quality":"auto","codec":"automatic","frameRate":60,"menuShortcut":"optionsCreate","touchControls":"ask","haptics":true,"vpnModeForRemote":true,"defaultScaling":"fit","showStatsOverlay":false}"#
        #expect(try JSONDecoder().decode(StreamSettings.self, from: Data(old.utf8)).keepSession == .s30)
    }

    /// stop() during the "waiting for release" retries must end start() at the next wake-up, not after ~15 s
    /// of retries (and never go on to open ctrl). Loopback only: nothing listens on 127.0.0.1:9295, so init is refused.
    @Test func stopDuringReleaseWaitEndsStart() async throws {
        let session = RemotePlaySession(host: "127.0.0.1", registKey: Array(repeating: 1, count: 16), rpKey: Array(repeating: 2, count: 16))
        let clock = ContinuousClock()
        let began = clock.now
        let start = Task { await session.start() }
        try await Task.sleep(for: .milliseconds(300))
        await session.stop()
        await start.value
        #expect(clock.now - began < .seconds(3))
    }
}
