import Foundation
import Testing
@testable import RemotePlayKit

@Suite("Loss monitor and lower-quality step")
struct LossMonitorTests {
    @Test func suggestsOnceAfterSustainedLoss() {
        var m = LossMonitor(threshold: 0.05, sustain: 3, minFrames: 10)
        var lost = 0, built = 0
        var fired: [Bool] = []
        _ = m.sample(framesLost: 0, framesAssembled: 0)
        for _ in 0..<6 {
            lost += 10; built += 50  // ~17 % loss
            fired.append(m.sample(framesLost: lost, framesAssembled: built))
        }
        #expect(fired == [false, false, true, false, false, false])
        // A clean second re-arms it.
        built += 60
        let r1 = m.sample(framesLost: lost, framesAssembled: built)
        #expect(!r1)
        for _ in 0..<3 {
            lost += 10; built += 50
            _ = m.sample(framesLost: lost, framesAssembled: built)
        }
        #expect(m.lossRate > 0.1)
    }

    @Test func ignoresQuietSecondsAndLowLoss() {
        var m = LossMonitor(threshold: 0.05, sustain: 2, minFrames: 10)
        _ = m.sample(framesLost: 0, framesAssembled: 0)
        let r2 = m.sample(framesLost: 3, framesAssembled: 2)  // 5 frames: too few to judge
        #expect(!r2)
        let r3 = m.sample(framesLost: 4, framesAssembled: 62)  // 1 of 61: fine
        #expect(!r3)
        let r4 = m.sample(framesLost: 4, framesAssembled: 122)
        #expect(!r4)
        #expect(m.lossRate == 0)
    }

    @Test func counterResetDoesNotGoNegative() {
        var m = LossMonitor(sustain: 1)
        _ = m.sample(framesLost: 100, framesAssembled: 1000)
        let r5 = m.sample(framesLost: 0, framesAssembled: 0)
        #expect(!r5)
    }

    @Test func lowerStepsDownBitrateThenResolution() throws {
        var s = StreamSettings()  // Auto: 1080p at 15 Mb/s
        s = try #require(s.loweredForLoss())
        #expect(s.launchSpec.bitrateKbps == 10_000 && s.launchSpec.height == 1080)
        s = try #require(s.loweredForLoss())
        #expect(s.launchSpec.bitrateKbps == 5_000 && s.launchSpec.height == 1080)
        s = try #require(s.loweredForLoss())
        #expect(s.launchSpec.height == 720 && s.launchSpec.bitrateKbps == 5_000)
        #expect(s.loweredForLoss() == nil)
    }
}

@Suite("Network check before connecting")
struct NetworkCheckTests {
    @Test func wifiIsFine() {
        #expect(NetworkSnapshot(link: .wifi).warning(awayMode: false) == nil)
        #expect(NetworkSnapshot(link: .wifi, usesVPN: true).title == "Wi-Fi · VPN")
    }

    @Test func cellularWithoutAwayModeWarns() {
        let cell = NetworkSnapshot(link: .cellular, isExpensive: true)
        #expect(cell.warning(awayMode: false)?.contains("Away mode") == true)
        #expect(cell.warning(awayMode: true)?.contains("data") == true)
    }

    @Test func constrainedAndExpensiveWarn() {
        #expect(NetworkSnapshot(link: .wifi, isConstrained: true).warning(awayMode: false)?.contains("Low Data") == true)
        #expect(NetworkSnapshot(link: .wifi, isExpensive: true).warning(awayMode: false)?.contains("hotspot") == true)
        #expect(NetworkSnapshot(link: .offline).warning(awayMode: true) == "No network connection.")
    }
}

@Suite("New settings decode and default")
struct NewSettingsTests {
    @Test func defaultsMatchTheBrief() {
        let s = StreamSettings()
        #expect(s.dynamicBitrate && s.wakeOnPlay && s.pauseInputOnControllerDrop && s.networkCheck && s.metalRenderer)
        #expect(s.highFrameRate == .auto && s.upscaling == .auto && s.awayMode == .auto)
        #expect(s.statsOverlay == .compact && s.codec == .automatic && s.haptics && s.keepSession != .off && s.restConsoleWhenDone)
        #expect(s.touchControls.title == "Auto")
    }

    @Test func legacySwitchesMapOver() throws {
        let old =
            #"{"quality":"auto","codec":"automatic","frameRate":60,"menuShortcut":"optionsCreate","touchControls":"ask","haptics":true,"#
            + #""vpnModeForRemote":false,"defaultScaling":"fit","showStatsOverlay":true}"#
        let s = try JSONDecoder().decode(StreamSettings.self, from: Data(old.utf8))
        #expect(s.awayMode == .off)
        #expect(s.statsOverlay == .full)
        var changed = s
        changed.metalRenderer = false
        changed.highFrameRate = .off
        let back = try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(changed))
        #expect(!back.metalRenderer && back.highFrameRate == .off)
    }

    @Test func autoSwitchResolves() {
        #expect(AutoSwitch.auto.resolve(automatic: true) && !AutoSwitch.auto.resolve(automatic: false))
        #expect(AutoSwitch.on.resolve(automatic: false) && !AutoSwitch.off.resolve(automatic: true))
    }
}
