import Testing
@testable import RemotePlayKit

@Suite("Input: change filter and menu chord (UX_SPEC 3.6)")
struct InputTests {
    @Test func firstStateAlwaysSends() {
        var filter = InputChangeFilter()
        #expect(filter.shouldSend(ControllerState()) == true)
        #expect(filter.shouldSend(ControllerState()) == false)
    }

    @Test func buttonChangeSendsTinyDriftDoesNot() {
        var filter = InputChangeFilter(analogThreshold: 0.05)
        var s = ControllerState()
        _ = filter.shouldSend(s)
        s.leftStick = [0.02, 0]
        #expect(filter.shouldSend(s) == false)
        s.buttons.insert(.faceBottom)
        #expect(filter.shouldSend(s) == true)
        s.leftStick = [0.5, 0]
        #expect(filter.shouldSend(s) == true)
    }

    @Test func returnToRestAlwaysSends() {
        var filter = InputChangeFilter(analogThreshold: 0.05)
        var s = ControllerState()
        s.r2 = 0.03
        _ = filter.shouldSend(s)
        s.r2 = 0
        #expect(filter.shouldSend(s) == true)
    }

    @Test func clampKeepsSticksInsideUnitCircle() {
        var s = ControllerState()
        s.leftStick = [1, 1]
        s.l2 = 1.4
        let c = s.clamped()
        #expect(abs((c.leftStick.x * c.leftStick.x + c.leftStick.y * c.leftStick.y) - 1) < 0.0001)
        #expect(c.l2 == 1)
    }

    @Test func chordFiresOnceAfterHold() {
        var d = MenuChordDetector()
        let t0 = ContinuousClock.now
        #expect(d.update(buttons: [.options, .create], at: t0) == .holding(progress: 0))
        if case .holding(let p) = d.update(buttons: [.options, .create], at: t0.advanced(by: .milliseconds(300))) {
            #expect(abs(p - 0.5) < 0.001)
        } else {
            Issue.record("expected holding")
        }
        #expect(d.update(buttons: [.options, .create, .faceBottom], at: t0.advanced(by: .milliseconds(600))) == .triggered)
        #expect(d.update(buttons: [.options, .create], at: t0.advanced(by: .milliseconds(900))) == .none)
        #expect(d.update(buttons: [], at: t0.advanced(by: .seconds(1))) == .none)
    }

    @Test func releasingEarlyCancels() {
        var d = MenuChordDetector()
        let t0 = ContinuousClock.now
        _ = d.update(buttons: [.options, .create], at: t0)
        #expect(d.update(buttons: [.options], at: t0.advanced(by: .milliseconds(200))) == .cancelled)
        #expect(d.update(buttons: [], at: t0.advanced(by: .milliseconds(300))) == .none)
    }

    @Test func countingSinkCounts() async {
        let sink = CountingInputSink()
        await sink.send(ControllerState())
        await sink.send(ControllerState())
        #expect(await sink.sent == 2)
    }
}

@Suite("Touch controls policy")
struct TouchControlsPolicyTests {
    @Test func controllerAlwaysHides() {
        for setting in StreamSettings.TouchControls.allCases {
            #expect(TouchControlsPolicy.atStreamStart(setting: setting, controllerConnected: true, alreadyAsked: false) == .hide)
        }
    }

    @Test func askOnlyOnce() {
        // Default setting: shown whenever there's no controller, asked or not.
        #expect(TouchControlsPolicy.atStreamStart(setting: .ask, controllerConnected: false, alreadyAsked: false) == .show)
        #expect(TouchControlsPolicy.atStreamStart(setting: .ask, controllerConnected: false, alreadyAsked: true) == .show)
    }

    @Test func alwaysAndNever() {
        #expect(TouchControlsPolicy.atStreamStart(setting: .always, controllerConnected: false, alreadyAsked: true) == .show)
        #expect(TouchControlsPolicy.atStreamStart(setting: .never, controllerConnected: false, alreadyAsked: false) == .hide)
    }

    @Test func shortcutButtons() {
        #expect(StreamSettings.MenuShortcut.optionsCreate.buttons == [.options, .create])
        #expect(StreamSettings.MenuShortcut.holdTouchpad.buttons == [.touchpad])
    }
}
