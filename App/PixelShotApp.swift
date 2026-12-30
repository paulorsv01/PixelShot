import AppIntents
import AppKit
import SwiftUI

@main
struct PixelShotApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model)
        } label: {
            Image(nsImage: .menuBarIcon(hasNews: delegate.model.updater?.newVersion != nil)).accessibilityLabel("PixelShot")
        }
        Settings {
            SettingsView(model: delegate.model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var isQuitting = false

    func applicationWillFinishLaunching(_: Notification) {
        AppDependencyManager.shared.add(dependency: self.model)
    }

    func applicationDidFinishLaunching(_: Notification) {
        // Tests run inside the app and must not take over the shortcuts or the history of the real one.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        model.start()
    }

    func application(_: NSApplication, open files: [URL]) { model.open(files) }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard model.hasUnfinishedWork else {
            model.prepareToQuit()
            return .terminateNow
        }
        // Not `.terminateLater`, because pressing ⌘Q again while that waits quits without asking anybody.
        if !isQuitting {
            isQuitting = true
            Task {
                if await model.finishBeforeQuitting() { app.terminate(nil) }
                isQuitting = false
            }
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_: Notification) { model.stop() }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { model.reopen() }
        return false
    }
}

private struct MenuContent: View {
    let model: AppModel

    var body: some View {
        if let session = model.recorder.session {
            RecordingMenu(recorder: model.recorder, session: session, shortcuts: model.preferences.shortcuts)
        } else {
            item("Capture", "viewfinder", .openStage)
            item("Capture Screen", "display", .captureScreen)
            item("Record", "record.circle", .record)
            Button("Scrolling Capture", systemImage: "arrow.up.and.down.text.horizontal") { model.capture(.scroll) }
            item("Measure", "ruler", .measure)
            Divider()
            item("History", "clock", .history)
        }
        if !model.pins.isEmpty {
            Menu("Pins", systemImage: "pin") {
                Button("Take Clicks Again") { model.pins.takeClicks() }.disabled(!model.pins.letClicksThrough)
                Button("Close All") { model.pins.closeAll() }
            }
        }
        Button("Open…", systemImage: "folder") { model.chooseFiles() }
        Button("Open from Clipboard", systemImage: "clipboard") { model.openClipboard() }
        Divider()
        if let updater = model.updater {
            Button(updater.title, systemImage: "arrow.down.circle") { updater.check() }
                .disabled(!updater.canCheck)
        }
        SettingsLink { Label("Settings…", systemImage: "gearshape") }
        Button("Quit PixelShot", systemImage: "xmark.rectangle") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func item(_ title: LocalizedStringKey, _ symbol: String, _ action: GlobalAction) -> some View {
        Button(title, systemImage: symbol) { model.perform(action) }
            .keyboardShortcut(model.preferences.shortcuts[action]?.menuShortcut)
    }
}

/// Everything the control on the screen does, because that one steps aside for the pointer.
private struct RecordingMenu: View {
    let recorder: RecordingController
    let session: RecordingSession
    let shortcuts: [GlobalAction: Shortcut]

    var body: some View {
        Group {
            Button("Stop Recording", systemImage: "stop.fill", action: recorder.stop).keyboardShortcut(shortcuts[.record]?.menuShortcut)
            Button(
                session.state == .paused ? "Resume" : "Pause", systemImage: session.state == .paused ? "play.fill" : "pause.fill",
                action: recorder.togglePause
            )
            if recorder.drawing != nil {
                Button("Draw and Measure", systemImage: "pencil.and.ruler", action: recorder.toggleDrawing)
                    .keyboardShortcut(shortcuts[.measure]?.menuShortcut)
            }
            if let camera = session.camera, camera.isConnected {
                Button(
                    camera.isShown ? "Hide Camera" : "Show Camera", systemImage: camera.isShown ? "video.slash" : "video",
                    action: camera.toggleShown
                )
            }
            Button("Discard", systemImage: "trash") { session.isAskingToDiscard = true }
        }
        .disabled(session.state == .finishing)
        Divider()
        Text("Hold ⌥ to use the bar on the screen")
    }
}

private extension NSImage {
    /// With a dot when there is something new, since the menu may stay closed for weeks. A debug build is purple, like
    /// its icon, because it often runs next to the released one.
    static func menuBarIcon(hasNews: Bool) -> NSImage {
        guard let icon = NSImage(named: "MenuBarIcon") else { return NSImage() }
        let image = NSImage(size: icon.size, flipped: false) { bounds in
            icon.draw(in: bounds)
            if hasNews {
                let dot = NSRect(x: bounds.maxX - 6, y: bounds.maxY - 6, width: 6, height: 6)
                NSColor.clear.setFill()
                NSGraphicsContext.current?.compositingOperation = .copy
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSColor.black.setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            #if DEBUG
            NSColor.systemPurple.set()
            bounds.fill(using: .sourceIn)
            #endif
            return true
        }
        #if !DEBUG
        image.isTemplate = true
        #endif
        return image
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
