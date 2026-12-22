import AppKit
import Testing
@testable import PixelShot

@MainActor struct ScreenAccessTests {
    /// From 27.3 on the list ignores what is dropped on it, and people would be told to do what can't work.
    @Test(arguments: [(26, 0, true), (27, 2, true), (27, 3, false), (28, 0, false)])
    func `The app is dropped on the list only where the list takes it`(major: Int, minor: Int, canDrop: Bool) {
        let route = ScreenAccessRoute(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 1))
        #expect((route == .drop) == canDrop)
    }

    @Test func `The guide goes under the list and clear of the window`() {
        let settings = CGRect(x: 300, y: 300, width: 720, height: 600)
        let guide = ScreenAccessGuide.frame(under: settings, in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        #expect(!guide.intersects(settings))
        #expect(guide.maxY < settings.minY)
        #expect(guide.midX > settings.midX)
    }

    /// Under a window that reaches the Dock, the guide would be out of sight.
    @Test(arguments: [CGRect(x: 0, y: 80, width: 720, height: 900), CGRect(x: 1700, y: -200, width: 720, height: 600)])
    func `The guide stays on the screen`(settings: CGRect) {
        let screen = CGRect(x: 0, y: 80, width: 1920, height: 960)
        #expect(screen.contains(ScreenAccessGuide.frame(under: settings, in: screen)))
    }
}
