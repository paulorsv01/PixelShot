import AppKit
import SwiftUI

@main
struct PixelShotApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("PixelShot", image: "MenuBarIcon") {
            MenuContent(model: delegate.model)
        }
        Settings {
            SettingsView(model: delegate.model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_: Notification) {
        // Tests run inside the app and must not take over the shortcuts or the history of the real one.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        model.start()
    }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard model.isRecording else { return .terminateNow }
        Task {
            await model.finishRecording()
            app.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_: Notification) { model.stop() }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { model.history.toggle() }
        return false
    }
}

private struct MenuContent: View {
    let model: AppModel

    var body: some View {
        item("Capture", "viewfinder", .openStage)
        item("Capture Screen", "display", .captureScreen)
        item("Record", "record.circle", .record)
        Button("Scrolling Capture", systemImage: "arrow.up.and.down.text.horizontal") { model.capture(.scroll) }
        item("Measure", "ruler", .measure)
        Divider()
        item("History", "clock", .history)
        Divider()
        SettingsLink { Label("Settings…", systemImage: "gearshape") }
        Button("Quit PixelShot", systemImage: "xmark.rectangle") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func item(_ title: LocalizedStringKey, _ symbol: String, _ action: GlobalAction) -> some View {
        Button(title, systemImage: symbol) { model.perform(action) }
            .keyboardShortcut(model.preferences.shortcuts[action]?.menuShortcut)
    }
}

private extension Shortcut {
    /// Shown next to the menu item. The global registration is what makes it work.
    var menuShortcut: KeyboardShortcut? {
        guard let character = Self.keyName(keyCode).lowercased().first, Self.keyName(keyCode).count == 1 else { return nil }
        var flags: SwiftUI.EventModifiers = []
        if eventModifiers.contains(.command) { flags.insert(.command) }
        if eventModifiers.contains(.shift) { flags.insert(.shift) }
        if eventModifiers.contains(.option) { flags.insert(.option) }
        if eventModifiers.contains(.control) { flags.insert(.control) }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: flags, localization: .custom)
    }
}
