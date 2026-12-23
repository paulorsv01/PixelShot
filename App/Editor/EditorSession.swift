import AppKit
import Observation
import PixelKit

/// A capture open in the editor, with what the user can do to the finished image.
@Observable
final class EditorSession {
    let record: ShotRecord
    let model: EditorModel
    var wallpaper: CGImage?
    @ObservationIgnored private let actions: Actions

    struct Actions {
        var copy: (CGImage, ShotRecord) -> Void
        var save: (CGImage, ShotRecord) -> Void
        var saveAs: (CGImage, ShotRecord) -> Void
        var pin: (CGImage, ShotRecord) -> Void
        var copyText: (CGImage) -> Void
        var handOff: () -> Void
        var dragFile: (CGImage, ShotRecord) -> URL?
        var finish: () -> Void
    }

    private var lastFill = Backdrop.Fill.wallpaper
    /// What is on disk, as the editor sees it. A saved redaction is still a layer here.
    @ObservationIgnored private var saved: ShotDocument
    /// Commands that wait for the person to be done.
    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<Bool, Never>] = [:]
    @ObservationIgnored private var isFinished = false
    @ObservationIgnored private var isClosed = false

    init(
        record: ShotRecord, image: CGImage, wallpaper: CGImage?, style: Layer.Style = Layer.Style(), redactionLook: Layer.RedactionLook = .pixelated,
        privacy: PrivacyReview? = nil, actions: Actions
    ) {
        self.record = record
        self.wallpaper = wallpaper
        self.actions = actions
        saved = record.document
        model = EditorModel(
            image: image, document: record.document, renderer: record.renderer, style: style, redactionLook: redactionLook, privacy: privacy
        )
    }

    var hasChanges: Bool { model.document != saved }
    func didSave() { saved = model.document }

    /// Whether the person pressed Done instead of just closing the window.
    func untilClosed() async -> Bool {
        guard !isClosed else { return isFinished }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiting[id] = $0 }
        } onCancel: {
            Task { @MainActor in self.waiting.removeValue(forKey: id)?.resume(returning: false) }
        }
    }

    func didFinish() { isFinished = true }

    func didClose() {
        isClosed = true
        model.privacy?.stop()
        waiting.values.forEach { $0.resume(returning: isFinished) }
        waiting = [:]
    }

    func rendered() -> CGImage? {
        model.endText()
        return model.renderer.render(model.image, document: model.document, wallpaper: wallpaper)
    }

    func copy() { rendered().map { actions.copy($0, record) } }
    func save() { rendered().map { actions.save($0, record) } }
    func saveAs() { rendered().map { actions.saveAs($0, record) } }
    func pin() { rendered().map { actions.pin($0, record) } }
    func dragFile() -> URL? { rendered().flatMap { actions.dragFile($0, record) } }
    /// From the finished picture, so that nothing covered or cropped comes along.
    func copyText() { rendered().map(actions.copyText) }
    /// Agents get what is stored, so this is also the end of the editing.
    func handOff() { actions.handOff() }
    func finish() { actions.finish() }

    func toggleBackdrop() {
        let fill = model.document.backdrop.fill
        if fill != .none { lastFill = fill }
        model.setBackdrop { $0.fill = fill == .none ? lastFill : .none }
    }
}
