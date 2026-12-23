import AppKit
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

    @Test func `A measurement stops only at the edges that people chose`() {
        // White on the left and only a little darker on the right.
        let image = Screens.image(
            width: 400, height: 300, boxes: [PixelRect(x: 200, y: 0, width: 200, height: 300)],
            color: CGColor(srgbRed: 0.96, green: 0.96, blue: 0.96, alpha: 1)
        )
        let model = EditorModel(image: image, document: ShotDocument(), renderer: ShotRenderer(scale: 1))
        func measured(_ sensitivity: EdgeDetector.Sensitivity) -> Layer.Content? {
            model.sensitivity = sensitivity
            model.tool = .measure
            model.begin(at: CGPoint(x: 20, y: 150))
            model.end()
            return model.selected?.content
        }
        #expect(measured(.high) == .distance(from: CGPoint(x: 0, y: 150), to: CGPoint(x: 200, y: 150)))
        #expect(measured(.low) == .distance(from: CGPoint(x: 20, y: 0), to: CGPoint(x: 20, y: 300)))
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

    private func select(_ model: EditorModel, _ point: CGPoint, extending: Bool = false) {
        model.tool = .select
        model.begin(at: point, extending: extending)
        model.end()
    }

    private let box = Layer(content: .rectangle(CGRect(x: 200, y: 50, width: 60, height: 40)))

    @Test func anArrowStaysWithWhatItWasDrawnTo() throws {
        let model = editor(ShotDocument(layers: [box]))
        model.tool = .arrow
        drag(model, from: CGPoint(x: 100, y: 70), to: CGPoint(x: 200, y: 70))
        select(model, CGPoint(x: 230, y: 50))
        drag(model, from: CGPoint(x: 230, y: 50), to: CGPoint(x: 240, y: 80))
        #expect(model.document.layers.last?.ends?.to == CGPoint(x: 210, y: 100))

        // Pulling the arrow away by its line lets go, so the box moves alone from then on.
        select(model, CGPoint(x: 128, y: 78))
        drag(model, from: CGPoint(x: 128, y: 78), to: CGPoint(x: 128, y: 128))
        let ends = try #require(model.document.layers.last?.ends)
        #expect(ends.to == CGPoint(x: 210, y: 150))
        select(model, CGPoint(x: 240, y: 80))
        model.nudgeSelected(dx: 10, dy: 0)
        #expect(model.document.layers.last?.ends?.to == ends.to)
    }

    @Test func severalLayersMoveChangeAndUndoTogether() {
        let other = Layer(content: .rectangle(CGRect(x: 20, y: 50, width: 60, height: 40)))
        let model = editor(ShotDocument(layers: [box, other]))
        drag(model, from: CGPoint(x: 5, y: 120), to: CGPoint(x: 390, y: 40))
        #expect(model.selection == [box.id, other.id])
        drag(model, from: CGPoint(x: 20, y: 70), to: CGPoint(x: 30, y: 75))
        #expect(model.document.layers.map(\.content) == [
            .rectangle(CGRect(x: 210, y: 55, width: 60, height: 40)), .rectangle(CGRect(x: 30, y: 55, width: 60, height: 40)),
        ])
        model.setStyle { $0.color = .blue }
        #expect(model.document.layers.allSatisfy { $0.style.color == .blue })
        model.undo()
        model.undo()
        #expect(model.document.layers == [box, other])
        #expect(!model.canUndo)

        select(model, CGPoint(x: 20, y: 70))
        #expect(model.selection == [other.id])
        select(model, CGPoint(x: 200, y: 70), extending: true)
        select(model, CGPoint(x: 20, y: 70), extending: true)
        #expect(model.selection == [box.id])
    }

    /// The copy of an arrow would otherwise keep pointing at the original.
    @Test func copiesPointAtCopies() throws {
        let model = editor(ShotDocument(layers: [box]))
        model.tool = .arrow
        drag(model, from: CGPoint(x: 100, y: 70), to: CGPoint(x: 200, y: 70))
        model.selectAll()
        model.duplicateSelected()
        #expect(model.document.layers.count == 4)
        let copies = model.selectedLayers
        #expect(copies.count == 2)
        #expect(copies.last?.end?.layer == copies.first?.id)
        #expect(copies.last?.ends?.to == CGPoint(x: 216, y: 86))
    }

    @Test func aNoteIsOneStepAndDisappearsWhenItIsEmptied() {
        let model = editor(ShotDocument(layers: [box]))
        model.write(box.id)
        for text in ["T", "Too small"] { model.updateText(text) }
        model.endText()
        #expect(model.document.layers.first?.label == "Too small")
        #expect(model.selection == [box.id])
        model.undo()
        #expect(model.document.layers == [box])

        model.redo()
        model.write(box.id)
        model.updateText("  \n")
        model.endText()
        #expect(model.document.layers.first?.label == nil)
        #expect(model.document.layers.count == 1)
    }

    /// Words past the edge are not in the finished picture.
    @Test func typingNeverLeavesThePicture() throws {
        let model = editor()
        model.writeText(at: CGPoint(x: 390, y: 50))
        model.updateText(String(repeating: "more words ", count: 4))
        let layer = try #require(model.editing)
        #expect(model.canvas.contains(layer.frame(renderer: model.renderer, canvas: model.canvas)))
    }

    @Test func whatACommandDrawsIsOneStepAndLeavesTheRestAlone() throws {
        let model = editor(ShotDocument(layers: [box]))
        let json = #"[{"id": "a", "type": "rectangle", "rect": [10, 10, 40, 40]}, {"type": "arrow", "to": "a", "label": "Here"}]"#
        try model.apply(JSONDecoder().decode([Annotation].self, from: Data(json.utf8)))
        #expect(model.document.layers.count == 3)
        #expect(model.document.layers.first == box)
        model.undo()
        #expect(model.document.layers == [box])
        #expect(!model.canUndo)
    }

    /// Typing in one place and reading in another looks like the text jumps, and a view that is too small hides the
    /// beginning of the line.
    @Test(arguments: [(false, nil), (true, nil), (false, 220), (true, 220)] as [(Bool, CGFloat?)])
    func typedWordsAreExactlyWhereTheyWillBeDrawn(isHandDrawn: Bool, width: CGFloat?) throws {
        let renderer = ShotRenderer(scale: 2)
        let words = "Configuração que ficou longa\ne outra linha"
        let layer = Layer(
            content: .text(words, origin: CGPoint(x: 20, y: 20)), style: Layer.Style(color: .black, isHandDrawn: isHandDrawn), width: width
        )
        let canvas = CGRect(x: 0, y: 0, width: 900, height: 400)
        let area = try #require(renderer.writingArea(for: layer, among: [layer], ruler: .pixels, canvas: canvas))
        let writer = LayerWriter(words)
        writer.show(area, at: .zero, scale: 2)

        func ink(_ draw: (CGContext) -> Void) throws -> CGRect {
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(
                data: nil, width: 900, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(.white)
            context.fill(canvas)
            context.translateBy(x: 0, y: 400)
            context.scaleBy(x: 1, y: -1)
            draw(context)
            let pixels = try #require(context.makeImage().flatMap { PixelBuffer($0) })
            let dark = PixelRect(x: 0, y: 0, width: 900, height: 400)
            return try #require(EdgeDetector(buffer: pixels).object(in: dark)).cgRect
        }
        let drawn = try ink { renderer.drawLayers([layer], ruler: .pixels, canvas: canvas, over: nil, in: $0) }
        let typed = try ink { context in
            context.translateBy(x: area.frame.minX, y: area.frame.minY)
            writer.draw(in: context)
        }
        #expect(abs(drawn.minX - typed.minX) <= 1 && abs(drawn.maxX - typed.maxX) <= 1, "\(drawn) \(typed)")
        #expect(abs(drawn.minY - typed.minY) <= 1 && abs(drawn.maxY - typed.maxY) <= 1, "\(drawn) \(typed)")
    }

    /// What is written on a picture has to stay on it, whichever came first.
    @Test func aPastedPictureGoesUnderWhatIsDrawnAndCountsAsPartOfTheCapture() throws {
        let model = editor()
        model.tool = .rectangle
        drag(model, from: CGPoint(x: 150, y: 120), to: CGPoint(x: 250, y: 180))
        let picture = Screens.image(width: 80, height: 60, boxes: [PixelRect(x: 0, y: 0, width: 80, height: 60)])
        try model.paste(picture, scale: 1, at: CGPoint(x: 200, y: 200))
        #expect(model.document.layers.map(\.isPicture) == [true, false])
        #expect(model.selected?.isPicture == true && model.tool == .select)
        model.arrangeSelected(inFront: true)
        #expect(model.document.layers.first?.isPicture == true)
        // A click with the ruler finds the edges of the picture and not what is under it.
        model.tool = .measure
        model.begin(at: CGPoint(x: 200, y: 200))
        model.end()
        #expect(model.selected?.content == .distance(from: CGPoint(x: 200, y: 170), to: CGPoint(x: 200, y: 230)))
        model.undo()
        model.undo()
        #expect(model.document.layers.count == 1)
        #expect(model.pixels?.makeImage(colorSpace: nil)?.color(200, 200) == [255, 255, 255, 255])
    }
}

private extension LayerWriter {
    /// Only what fits in the view, as on the screen.
    func draw(in context: CGContext) {
        context.clip(to: bounds)
        let graphics = NSGraphicsContext(cgContext: context, flipped: true)
        for view in subviews { view.displayIgnoringOpacity(view.bounds, in: graphics) }
    }
}
