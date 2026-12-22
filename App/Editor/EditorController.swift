import AppKit
import Observation
import PixelKit
import SwiftUI

/// A capture open in the editor, with what the user can do to the finished image.
@Observable
final class EditorSession {
    let record: ShotRecord
    let model: EditorModel
    var wallpaper: CGImage?
    @ObservationIgnored var actions: Actions

    struct Actions {
        var copy: (CGImage, ShotRecord) -> Void
        var save: (CGImage, ShotRecord) -> Void
        var pin: (CGImage, ShotRecord) -> Void
        var dragFile: (CGImage, ShotRecord) -> URL?
        var finish: () -> Void
    }

    private var lastFill = Backdrop.Fill.wallpaper

    init(record: ShotRecord, image: CGImage, wallpaper: CGImage?, actions: Actions) {
        self.record = record
        self.wallpaper = wallpaper
        self.actions = actions
        model = EditorModel(image: image, document: record.document, renderer: record.renderer)
    }

    func rendered() -> CGImage? {
        model.endText()
        return model.renderer.render(model.image, document: model.document, wallpaper: wallpaper)
    }

    func copy() { rendered().map { actions.copy($0, record) } }
    func save() { rendered().map { actions.save($0, record) } }
    func pin() { rendered().map { actions.pin($0, record) } }
    func dragFile() -> URL? { rendered().flatMap { actions.dragFile($0, record) } }
    func finish() { actions.finish() }

    func toggleBackdrop() {
        let fill = model.document.backdrop.fill
        if fill != .none { lastFill = fill }
        model.setBackdrop { $0.fill = fill == .none ? lastFill : .none }
    }
}

/// Opens editor windows, at most one per capture.
final class EditorController: NSObject, NSWindowDelegate {
    private struct OpenEditor {
        let window: NSWindow
        let session: EditorSession
    }

    private var editors: [UUID: OpenEditor] = [:]
    /// Stores the edits of a session. Returns whether it worked.
    private let commit: (EditorSession) async -> Bool

    init(commit: @escaping (EditorSession) async -> Bool) {
        self.commit = commit
    }

    var hasOpenEditors: Bool { !editors.isEmpty }

    func focus(_ id: UUID) -> Bool {
        guard let editor = editors[id] else { return false }
        show(editor.window)
        return true
    }

    func open(_ session: EditorSession) {
        guard !focus(session.record.id) else { return }
        session.actions.finish = { [weak self, weak session] in
            guard let self, let session else { return }
            Task { await self.finish(session) }
        }
        let host = NSHostingController(rootView: EditorView(session: session))
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: host)
        window.styleMask.insert(.fullSizeContentView)
        window.title = session.record.title
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.setContentSize(Self.size(for: session))
        window.center()
        editors[session.record.id] = OpenEditor(window: window, session: session)
        show(window)
    }

    private func finish(_ session: EditorSession) async {
        guard await commit(session) else { return }
        editors[session.record.id]?.window.close()
    }

    private func show(_ window: NSWindow) {
        // An ordinary app while editing, so the window shows up in the Dock and in ⌘Tab.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private static func size(for session: EditorSession) -> CGSize {
        let area = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        let scale = session.record.scale
        return CGSize(
            width: min(max(CGFloat(session.record.pixelWidth) / scale + 290, EditorView.minSize.width), area.width * 0.9),
            height: min(max(CGFloat(session.record.pixelHeight) / scale + 170, EditorView.minSize.height), area.height * 0.9)
        )
    }

    func windowShouldClose(_ window: NSWindow) -> Bool {
        guard let editor = editors.values.first(where: { $0.window === window }), editor.session.model.canUndo else {
            return true
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Keep your changes to this screenshot?")
        alert.informativeText = String(localized: "Redacted areas are removed from the original for good.")
        alert.addButton(withTitle: String(localized: "Keep Changes"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Discard")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn: Task { await self?.finish(editor.session) }
            case .alertThirdButtonReturn: window.close()
            default: break
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        editors = editors.filter { $0.value.window !== window }
        if editors.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}
