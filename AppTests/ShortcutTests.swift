import Carbon.HIToolbox
import Testing
@testable import PixelShot

@MainActor struct ShortcutTests {
    private func enabled(_ shortcut: Shortcut) -> [[String: Any]] {
        [[
            kHISymbolicHotKeyEnabled: true, kHISymbolicHotKeyCode: Int(shortcut.keyCode),
            kHISymbolicHotKeyModifiers: Int(shortcut.modifiers),
        ]]
    }

    /// The settings would tell people to turn off something that their Mac doesn't list.
    @Test func `The picture of the Touch Bar only counts where there is one`() throws {
        let history = try #require(ShortcutSet.macOS.shortcuts[.history])
        #expect(history.isTaken(in: enabled(history), hasTouchBar: true))
        #expect(!history.isTaken(in: enabled(history), hasTouchBar: false))
    }

    @Test func `A shortcut of macOS counts while it is on`() throws {
        let capture = try #require(ShortcutSet.macOS.shortcuts[.openStage])
        let record = try #require(ShortcutSet.macOS.shortcuts[.record])
        #expect(capture.isTaken(in: enabled(capture), hasTouchBar: false))
        #expect(!capture.isTaken(in: enabled(record), hasTouchBar: false))
    }
}
