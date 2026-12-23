import AppKit
import PixelKit
import SwiftUI

/// The strip with past captures along the bottom of the screen.
final class HistoryController {
    private let library: ShotLibrary
    private let actions: HistoryActions
    private var panel: HistoryPanel?

    init(library: ShotLibrary, actions: HistoryActions) {
        self.library = library
        self.actions = actions
    }

    var isOpen: Bool { panel != nil }

    func toggle() { isOpen ? close() : open() }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func open() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let frame = CGRect(x: area.minX + 12, y: area.minY + 12, width: area.width - 24, height: 304)
        let panel = HistoryPanel(frame: frame)
        panel.onClose = { [weak self] in self?.close() }
        var actions = actions
        func openingWindow(_ open: @escaping (UUID) -> Void) -> (UUID) -> Void {
            { [weak self] in
                // macOS only lets the app come forward while one of its panels has the keyboard.
                NSApp.activate()
                self?.close()
                open($0)
            }
        }
        actions.edit = openingWindow(actions.edit)
        actions.compare = openingWindow(actions.compare)
        actions.saveAs = openingWindow(actions.saveAs)
        panel.contentView = NSHostingView(rootView: HistoryView(library: library, actions: actions))
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        // Commands can delete captures without going through the app.
        Task { await library.load() }
    }
}

struct HistoryActions {
    var edit: (UUID) -> Void
    var copy: (UUID) -> Void
    var save: (UUID) -> Void
    var saveAs: (UUID) -> Void
    var pin: (UUID) -> Void
    var copyText: (UUID) -> Void
    var handOff: (UUID) -> Void
    var compare: (UUID) -> Void
    var join: (_ ids: [UUID], _ isStacked: Bool) -> Void
    var dragFile: (UUID) -> URL?
}

private final class HistoryPanel: NSPanel {
    var onClose: (() -> Void)?

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_: Any?) { onClose?() }

    /// Clicking anywhere else puts the history away, like a menu.
    override func resignKey() {
        super.resignKey()
        onClose?()
    }
}
