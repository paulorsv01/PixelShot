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
        var pin: (CGImage, ShotRecord) -> Void
        var dragFile: (CGImage, ShotRecord) -> URL?
        var finish: () -> Void
    }

    private var lastFill = Backdrop.Fill.wallpaper

    init(record: ShotRecord, image: CGImage, wallpaper: CGImage?, style: Layer.Style = Layer.Style(), actions: Actions) {
        self.record = record
        self.wallpaper = wallpaper
        self.actions = actions
        model = EditorModel(image: image, document: record.document, renderer: record.renderer, style: style)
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
