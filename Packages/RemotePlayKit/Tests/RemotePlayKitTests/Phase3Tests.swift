import Foundation
import Testing
@testable import RemotePlayKit

@Suite("Touch layouts, Away mode and cover screen")
struct Phase3Tests {
    @Test func layoutMovesScalesHidesAndClamps() {
        var layout = TouchLayout()
        #expect(layout.isDefault)
        layout.move(.dpad, byFraction: 0.2, -0.1)
        layout.move(.dpad, byFraction: 5, 0)
        #expect(layout.placement(.dpad).dx == 1)
        #expect(abs(layout.placement(.dpad).dy + 0.1) < 1e-9)
        layout.setScale(.faceButtons, 9)
        #expect(layout.placement(.faceButtons).scale == TouchLayout.scaleRange.upperBound)
        layout.setScale(.faceButtons, .nan)
        #expect(layout.placement(.faceButtons).scale == TouchLayout.scaleRange.upperBound)
        layout.move(.l3, byFraction: .infinity, .nan)
        #expect(layout.placement(.l3).dx == 0 && layout.placement(.l3).dy == 0)
        layout.toggleHidden(.system)
        #expect(layout.placement(.system).hidden)
        #expect(!layout.isDefault)
        layout.reset()
        #expect(layout.isDefault)
    }

    @Test func layoutIsSavedPerConsole() throws {
        var lib = ConsoleLibrary()
        lib.addManual(address: HostAddress("100.84.12.7")!, name: "A", vpnMode: true)
        lib.addManual(address: HostAddress("192.168.1.2")!, name: "B", vpnMode: false)
        let a = lib.consoles[0].id
        var layout = TouchLayout()
        layout.toggleHidden(.r3)
        lib.setTouchLayout(a, layout)
        lib.setAwayMode(a, .off)
        let back = try JSONDecoder().decode(ConsoleLibrary.self, from: JSONEncoder().encode(lib))
        #expect(back.console(a)?.touchLayout?.placement(.r3).hidden == true)
        #expect(back.console(a)?.awayMode == .off)
        #expect(back.consoles[1].touchLayout == nil && back.consoles[1].awayMode == .auto)
        // Resetting to the default stores nothing.
        lib.setTouchLayout(a, TouchLayout())
        #expect(lib.console(a)?.touchLayout == nil)
    }

    @Test func awayModeConsoleChoiceWins() {
        #expect(AwayMode.isOn(global: .off, console: .on, markedVPN: false, isLocal: true))
        #expect(!AwayMode.isOn(global: .on, console: .off, markedVPN: true, isLocal: false))
        #expect(AwayMode.isOn(global: .auto, console: .auto, markedVPN: false, isLocal: false))
        #expect(AwayMode.isOn(global: .auto, console: .auto, markedVPN: true, isLocal: true))
        #expect(!AwayMode.isOn(global: .auto, console: .auto, markedVPN: false, isLocal: true))
        #expect(!AwayMode.isOn(global: .off, console: .auto, markedVPN: true, isLocal: false))
        #expect(AwayMode.isOn(global: .on, console: .auto, markedVPN: false, isLocal: true))
    }

    @Test func coverScreenGeometry() {
        #expect(StreamLayout.isCoverScreen(CGSize(width: 466, height: 678)))  // Duo cover, portrait
        #expect(!StreamLayout.isCoverScreen(CGSize(width: 678, height: 466)))  // landscape: normal stream
        #expect(!StreamLayout.isCoverScreen(CGSize(width: 402, height: 874)))  // ordinary iPhone
        #expect(!StreamLayout.isCoverScreen(CGSize(width: 744, height: 1133)))  // iPad mini
        #expect(!StreamLayout.isCoverScreen(CGSize(width: 951, height: 669)))  // Duo inner (~1.4:1)
        #expect(!StreamLayout.isCoverScreen(.zero))
    }
}

/// Review fix: controls can't be dragged or pinched off screen; one control can be reset alone.
@Suite("Touch layout editor limits")
struct TouchLayoutLimitTests {
    let area = CGSize(width: 1000, height: 500)
    // A 100×50 group whose home is the bottom-right corner area.
    let home = CGRect(x: 850, y: 400, width: 100, height: 50)

    @Test func dragPastTheEdgeStopsAtTheEdge() {
        var p = TouchLayout.Placement()
        p.dx = 0.5; p.dy = -2
        let c = TouchLayout.clamped(p, home: home, area: area)
        #expect(abs(c.dx * 1000 - 50) < 1e-9)  // right edge: 950 + 50 = 1000
        #expect(abs(c.dy * 500 + 400) < 1e-9)  // top edge: y 400 − 400 = 0
    }

    @Test func insideIsUnchanged() {
        var p = TouchLayout.Placement()
        p.dx = -0.3; p.dy = -0.2
        #expect(TouchLayout.clamped(p, home: home, area: area) == p)
    }

    @Test func scaleCountsAndOversizeCentres() {
        var p = TouchLayout.Placement()
        p.scale = 1.8
        p.dx = 1
        let c = TouchLayout.clamped(p, home: home, area: area)
        #expect(abs((900 + c.dx * 1000) + 90 - 1000) < 1e-9)  // centre + scaled half-width hits the edge
        let big = CGRect(x: 0, y: 0, width: 1200, height: 50)
        #expect(abs(TouchLayout.clamped(TouchLayout.Placement(), home: big, area: area).dx + 0.1) < 1e-9)
    }

    @Test func resetOneControl() {
        var layout = TouchLayout()
        layout.move(.dpad, byFraction: 0.2, 0.1)
        layout.toggleHidden(.r3)
        layout.reset(.dpad)
        #expect(layout.isDefault(.dpad))
        #expect(!layout.isDefault(.r3))
    }
}
