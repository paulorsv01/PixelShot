import AppKit
import Testing
@testable import PixelShot

struct PinTests {
    private let screen = NSScreen.main

    private func panel(_ size: CGSize = CGSize(width: 300, height: 200)) -> PinPanel {
        PinPanel(NSView(), size: size, title: "", on: screen)
    }

    /// Something that covers the screen and takes no clicks could never be closed.
    @Test func aPinThatLetsClicksThroughSaysSo() {
        let panel = panel()
        var changes = 0
        panel.onChange = { changes += 1 }
        panel.letsClicksThrough = true
        #expect(panel.ignoresMouseEvents && changes == 1)
        panel.letsClicksThrough = false
        #expect(!panel.ignoresMouseEvents && changes == 2)
    }

    @Test func itNeverFadesAway() {
        let panel = panel()
        panel.setOpacity(-1)
        #expect(panel.alphaValue > 0.15)
        panel.setOpacity(3)
        #expect(panel.alphaValue == 1)
    }

    @Test func aLargePictureCanStillBeSeenAtItsSize() throws {
        let area = try #require(screen).visibleFrame.size
        let size = CGSize(width: area.width * 2, height: area.height * 2)
        let panel = panel(size)
        #expect(panel.frame.width <= area.width)
        let middle = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        panel.showActualSize()
        #expect(panel.frame.size == size)
        #expect(abs(panel.frame.midX - middle.x) <= 1 && abs(panel.frame.midY - middle.y) <= 1)
    }
}
