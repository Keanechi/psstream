import Testing
@testable import RemotePlayKit

@Suite("Input pipeline: merge, filter, chord (runs on the input queue)")
struct InputPipelineTests {
    let t0 = ContinuousClock.now

    private func pad(_ buttons: ControllerState.Buttons = [], left: SIMD2<Float> = .zero) -> ControllerState {
        var s = ControllerState()
        s.buttons = buttons
        s.leftStick = left
        return s
    }

    @Test func mergesSourcesAndFiltersRepeats() {
        var p = InputPipeline()
        var touch = ControllerState()
        touch.buttons = [.faceBottom]
        touch.r2 = 0.5
        _ = p.update(.pad, pad([.l1], left: [0.5, 0]), at: t0)
        let out = p.update(.touch, touch, at: t0)
        #expect(out.send?.buttons == [.l1, .faceBottom])
        #expect(out.send?.leftStick == [0.5, 0])
        #expect(out.send?.r2 == 0.5)
        #expect(p.update(.touch, touch, at: t0).send == nil)
    }

    @Test func firstRealUseIsReportedOnce() {
        var p = InputPipeline()
        #expect(p.update(.pad, pad(), at: t0).becameInUse == false)
        #expect(p.update(.pad, pad([.faceTop]), at: t0).becameInUse == true)
        #expect(p.update(.pad, pad(), at: t0).becameInUse == false)
        #expect(p.controllerInUse)
    }

    @Test func chordRingProgressesFiresOnceAndResets() {
        var p = InputPipeline()
        p.chord = [.options, .create]
        let start = p.update(.pad, pad([.options, .create]), at: t0)
        #expect(start.chordHeld == true)
        #expect(start.chordProgress == nil)  // 0 → 0, nothing new for the ring
        let mid = p.tickChord(at: t0 + .milliseconds(300))
        #expect(mid.chordProgress == 0.5)
        #expect(p.tickChord(at: t0 + .milliseconds(300)).chordProgress == nil)
        let fired = p.tickChord(at: t0 + .milliseconds(600))
        #expect(fired.chordFired)
        #expect(fired.chordProgress == 0)
        #expect(fired.chordHeld == false)
        #expect(p.tickChord(at: t0 + .milliseconds(900)).chordFired == false)
    }

    @Test func touchAndKeyboardDontTouchTheChord() {
        var p = InputPipeline()
        _ = p.update(.pad, pad([.options, .create]), at: t0)
        let out = p.update(.touch, pad([.faceTop]), at: t0)
        #expect(out.chordHeld == nil)
        #expect(out.chordProgress == nil)
    }

    @Test func typingIgnoresKeysAndReleasesHeldOnes() {
        var p = InputPipeline()
        _ = p.update(.keyboard, pad([.dpadUp]), at: t0)
        let start = p.setKeyboardTyping(true)
        #expect(start.send == ControllerState())
        #expect(p.update(.keyboard, pad([.dpadDown]), at: t0).send == nil)
        _ = p.setKeyboardTyping(false)
        #expect(p.update(.keyboard, pad([.dpadDown]), at: t0).send?.buttons == [.dpadDown])
    }

    @Test func dropResendsNeutralAndClearsRing() {
        var p = InputPipeline()
        _ = p.update(.pad, pad(), at: t0)
        _ = p.update(.pad, pad([.options, .create]), at: t0)
        _ = p.tickChord(at: t0 + .milliseconds(300))
        let out = p.controllerDropped(resendNeutral: true, at: t0 + .milliseconds(310))
        #expect(out.send == ControllerState())
        #expect(out.chordProgress == 0)
        #expect(p.controllerInUse == false)
        // Without the pause setting, an unchanged neutral state isn't sent twice.
        #expect(p.controllerDropped(resendNeutral: false, at: t0).send == nil)
        #expect(p.controllerDropped(resendNeutral: true, at: t0).send == ControllerState())
    }
}
