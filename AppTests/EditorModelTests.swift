import CoreGraphics
import PixelKit
import Testing
@testable import PixelShot

@MainActor
struct EditorModelTests {
    private func editor(_ document: ShotDocument = ShotDocument()) -> EditorModel {
        EditorModel(image: Screens.display().image, document: document, renderer: ShotRenderer(scale: 1))
    }

    private func drag(_ model: EditorModel, from: CGPoint, to: CGPoint, constrained: Bool = false) {
        model.begin(at: from)
        model.drag(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2))
        model.drag(to: to, constrained: constrained)
        model.end()
    }

    @Test func aWholeDragIsOneUndoStep() {
        let model = editor()
        model.tool = .rectangle
        drag(model, from: CGPoint(x: 10, y: 10), to: CGPoint(x: 90, y: 60))
        #expect(model.document.layers.map(\.content) == [.rectangle(CGRect(x: 10, y: 10, width: 80, height: 50))])
        model.undo()
        #expect(model.document.layers.isEmpty)
        #expect(!model.canUndo)
        model.redo()
        #expect(model.document.layers.count == 1)
    }

    @Test(arguments: [EditorModel.Tool.arrow, .rectangle, .highlight, .redaction, .spotlight])
    func aStrayClickLeavesNothing(tool: EditorModel.Tool) {
        let model = editor()
        model.tool = tool
        model.begin(at: CGPoint(x: 50, y: 50))
        model.end()
        #expect(model.document.layers.isEmpty)
        #expect(!model.canUndo)
    }

    @Test func countersContinueFromTheHighestNumber() {
        let model = editor()
        model.tool = .counter
        for x in [20, 60, 100] {
            model.begin(at: CGPoint(x: x, y: 20))
            model.end()
        }
        model.tool = .select
        model.begin(at: CGPoint(x: 20, y: 20))
        model.end()
        model.deleteSelected()
        model.tool = .counter
        model.begin(at: CGPoint(x: 140, y: 20))
        model.end()
        let numbers = model.document.layers.compactMap { if case let .counter(_, number) = $0.content { number } else { nil } }
        #expect(numbers == [2, 3, 4])
    }

    @Test func movingAndResizingChangeTheSameLayer() throws {
        let model = editor()
        model.tool = .redaction
        drag(model, from: CGPoint(x: 20, y: 20), to: CGPoint(x: 80, y: 60))
        model.tool = .select
        drag(model, from: CGPoint(x: 50, y: 40), to: CGPoint(x: 60, y: 45))
        #expect(model.document.redactions == [CGRect(x: 30, y: 25, width: 60, height: 40)])
        drag(model, from: CGPoint(x: 90, y: 65), to: CGPoint(x: 120, y: 100))
        #expect(model.document.redactions == [CGRect(x: 30, y: 25, width: 90, height: 75)])
    }

    @Test func emptyTextIsDiscardedAndTypedTextIsOneStep() {
        let model = editor()
        model.tool = .text
        model.begin(at: CGPoint(x: 50, y: 50))
        model.end()
        model.endText()
        #expect(model.document.layers.isEmpty)

        model.begin(at: CGPoint(x: 50, y: 50))
        model.end()
        for text in ["H", "Hi"] { model.updateText(text) }
        model.endText()
        #expect(model.document.layers.count == 1)
        model.undo()
        #expect(model.document.layers.isEmpty)
        #expect(!model.canUndo)
    }

    @Test func measuringADragFindsTheObjectAndAClickFindsTheGap() {
        let model = editor()
        model.tool = .measure
        drag(model, from: CGPoint(x: 30, y: 50), to: CGPoint(x: 150, y: 120))
        model.begin(at: CGPoint(x: 150, y: 80))
        model.end()
        #expect(model.document.layers.map(\.content) == [
            .bounds(Screens.left), .distance(from: CGPoint(x: 140, y: 80), to: CGPoint(x: 160, y: 80)),
        ])
    }

    @Test func cropStaysInsideTheImageAndIgnoresAccidents() {
        let model = editor()
        model.tool = .crop
        drag(model, from: CGPoint(x: 300, y: 200), to: CGPoint(x: 900, y: 900))
        #expect(model.document.crop == PixelRect(x: 300, y: 200, width: 100, height: 100))
        model.begin(at: CGPoint(x: 10, y: 10))
        model.drag(to: CGPoint(x: 12, y: 12))
        model.end()
        #expect(model.document.crop == PixelRect(x: 300, y: 200, width: 100, height: 100))
    }

    @Test func aSliderIsOneUndoStep() {
        let model = editor(ShotDocument(backdrop: Backdrop(fill: .windowColor)))
        for padding in [0.1, 0.12, 0.2] { model.previewBackdrop { $0.padding = padding } }
        model.commitPreview()
        model.undo()
        #expect(model.document.backdrop.padding == Backdrop().padding)
        #expect(!model.canUndo)
    }
}
