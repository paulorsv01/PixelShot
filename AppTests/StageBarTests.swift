import AppKit
import Testing
@testable import PixelShot

@MainActor
struct StageBarTests {
    /// The controls that go away with the options once sent the search for the next one to focus into a loop, with the
    /// frozen screen covering everything. A regression shows up as a test that never ends.
    @Test(arguments: [0, 25]) func theBarChangesWhileItIsOnTheScreen(pause: Int) async throws {
        let display = Screens.display()
        let preferences = Preferences(defaults: UserDefaults(suiteName: "StageBarTests")!)
        let model = StageModel(displays: [display], mode: .area)
        let window = NSWindow(contentRect: display.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = StageView(display: display, model: model, preferences: preferences)
        window.orderBack(nil)
        defer { window.close() }
        await model.prepare()

        for _ in 0 ..< 3 {
            for change in [
                { model.select(.measure) }, { model.select(.video) }, { model.isShowingOptions = true }, { model.select(.photo) },
                { model.isShowingOptions = true }, { model.select(.measure) }, { model.select(.dp) }, { model.select(.window) },
            ] {
                change()
                try await Task.sleep(for: .milliseconds(pause))
            }
        }
        #expect(model.mode == .window)
    }
}
