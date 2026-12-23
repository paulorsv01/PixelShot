import AppKit
import SwiftUI

/// The windows of the app: the ones that work on one capture each, such as the editor, and the introduction. A capture
/// is open in one of them at most.
final class CaptureWindows: NSObject, NSWindowDelegate {
    struct Content {
        let id: UUID
        let title: String
        /// Without a title bar, and dark in every appearance.
        var isImmersive = false
        let size: CGSize
        let view: AnyView
        /// Whether closing the window would lose something.
        var hasChanges: () -> Bool = { false }
        var warning: () -> String = { "" }
        /// Stores the changes. Returns whether it worked.
        var commit: () async -> Bool = { true }
        var didClose: () -> Void = {}
    }

    private struct OpenWindow {
        let window: NSWindow
        let content: Content
    }

    private var open: [UUID: OpenWindow] = [:]

    func focus(_ id: UUID) -> Bool {
        guard let window = open[id]?.window else { return false }
        show(window)
        return true
    }

    func open(_ content: Content) {
        guard !focus(content.id) else { return }
        let host = NSHostingController(rootView: content.view.toggleStyle(AccentToggleStyle()))
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: host)
        window.styleMask.insert(.fullSizeContentView)
        window.title = content.title
        if content.isImmersive {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.appearance = NSAppearance(named: .darkAqua)
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = true
            }
            host.safeAreaRegions = []
        }
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.setContentSize(content.size)
        window.center()
        open[content.id] = OpenWindow(window: window, content: content)
        show(window)
    }

    /// Stores the changes and closes the window, which stays open when that fails.
    func finish(_ id: UUID, then work: @escaping () -> Void = {}) {
        guard let open = open[id] else { return }
        Task { if await finish(open) { work() } }
    }

    private func finish(_ open: OpenWindow) async -> Bool {
        guard await open.content.commit() else { return false }
        open.window.close()
        return true
    }

    var haveChanges: Bool { open.values.contains { $0.content.hasChanges() } }

    /// Asks about one window after the other. Returns false when somebody would rather stay or something can't be stored.
    func askBeforeQuitting() async -> Bool {
        while let next = open.values.first(where: { $0.content.hasChanges() }) {
            show(next.window)
            // Closing the window asked already, and that answer is still missing.
            guard next.window.attachedSheet == nil, await ask(next) else { return false }
        }
        return true
    }

    /// Quitting closes the windows too, but it is not the user who is done with them.
    func prepareToQuit() { open.values.forEach { $0.window.delegate = nil } }

    /// The size of the capture with room for the controls around it, as far as the screen allows.
    static func size(for pixels: CGSize, scale: CGFloat, controls: CGSize, minimum: CGSize) -> CGSize {
        let area = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        return CGSize(
            width: min(max(pixels.width / scale + controls.width, minimum.width), area.width * 0.9),
            height: min(max(pixels.height / scale + controls.height, minimum.height), area.height * 0.9)
        )
    }

    private func show(_ window: NSWindow) {
        // An ordinary app while one is open, so the window shows up in the Dock and in ⌘Tab.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // System Settings opens the app again and stays in front of it.
        window.orderFrontRegardless()
    }

    func windowShouldClose(_ window: NSWindow) -> Bool {
        guard let closing = open.values.first(where: { $0.window === window }), closing.content.hasChanges() else { return true }
        Task { await ask(closing) }
        return false
    }

    /// Returns whether the window is closed after it, with the changes stored or thrown away.
    @discardableResult
    private func ask(_ open: OpenWindow) async -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Keep your changes?")
        alert.informativeText = open.content.warning()
        alert.addButton(withTitle: String(localized: "Keep Changes"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Discard")).hasDestructiveAction = true
        switch await alert.beginSheetModal(for: open.window) {
        case .alertFirstButtonReturn: return await finish(open)
        case .alertThirdButtonReturn:
            open.window.close()
            return true
        default: return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let closed = open.first(where: { $0.value.window === window }) else { return }
        open[closed.key] = nil
        closed.value.content.didClose()
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}
