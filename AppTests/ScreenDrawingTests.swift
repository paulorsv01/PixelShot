import AppKit
import PixelKit
import Testing
@testable import PixelShot

@MainActor @Suite(.timeLimit(.minutes(1))) struct ScreenDrawingTests {
    /// Away from every display.
    private static let area = CGRect(x: -40000, y: -40000, width: 400, height: 300)
    private static let blank = Screens.image(width: 400, height: 300, boxes: [])

    /// The recording started over an empty screen, and now there is something else on it.
    private func drawing(_ layers: [Layer] = [], sees image: CGImage? = Screens.display().image) -> ScreenDrawing {
        let source = ScreenDrawing.Source(area: Self.area) { AsyncThrowingStream { continuation in if let image { continuation.yield(image) } } }
        return ScreenDrawing(
            over: Self.blank, scale: 1, document: ShotDocument(layers: layers), style: Layer.Style(), source: source, takesKeyboard: false
        )
    }

    private func opened(_ tool: EditorModel.Tool, _ layers: [Layer] = []) async -> ScreenDrawing {
        let drawing = drawing(layers)
        drawing.toggle()
        drawing.choose(tool)
        while tool == .measure, !drawing.canMeasure { await Task.yield() }
        return drawing
    }

    private func drag(_ drawing: ScreenDrawing, from: CGPoint, to: CGPoint) {
        drawing.pointerDown(at: from)
        drawing.pointerDragged(to: to)
        drawing.pointerUp()
    }

    private func contents(_ drawing: ScreenDrawing) -> [Layer.Content] { drawing.drawing.layers.map(\.content) }

    @Test func `A click keeps the gap that is on the screen now, and not the one from when the recording started`() async {
        let drawing = await opened(.measure)
        defer { drawing.close() }
        drawing.pointerMoved(to: CGPoint(x: 150, y: 80))
        #expect(drawing.drawing.live != nil)
        drawing.pointerDown(at: CGPoint(x: 150, y: 80))
        drawing.pointerUp()
        #expect(contents(drawing) == [.distance(from: CGPoint(x: 140, y: 80), to: CGPoint(x: 160, y: 80))])
    }

    @Test func `A drag shrinks to what is inside of it`() async {
        let drawing = await opened(.measure)
        defer { drawing.close() }
        drag(drawing, from: CGPoint(x: 30, y: 50), to: CGPoint(x: 148, y: 120))
        #expect(contents(drawing) == [.bounds(Screens.left)])
    }

    /// A number from an older picture would look just as right.
    @Test func `Nothing is measured before there is a picture of the screen`() async {
        let drawing = drawing(sees: nil)
        defer { drawing.close() }
        drawing.toggle()
        drawing.choose(.measure)
        drawing.pointerMoved(to: CGPoint(x: 150, y: 80))
        #expect(drawing.drawing.live == nil)
        drawing.pointerDown(at: CGPoint(x: 150, y: 80))
        drawing.pointerUp()
        #expect(contents(drawing).isEmpty)
    }

    /// In the editor, that point is a handle of the first one.
    @Test func `An arrow can start where the last one ended`() async {
        let drawing = await opened(.arrow)
        defer { drawing.close() }
        let points = [CGPoint(x: 20, y: 20), CGPoint(x: 200, y: 40), CGPoint(x: 90, y: 250)]
        drag(drawing, from: points[0], to: points[1])
        drag(drawing, from: points[1], to: points[2])
        #expect(contents(drawing) == [.arrow(from: points[0], to: points[1]), .arrow(from: points[1], to: points[2])])
    }

    @Test func `Going back to the app keeps what was drawn and nothing of a text without words`() async {
        let measured = Layer(content: .bounds(Screens.left))
        let drawing = await opened(.text, [measured])
        defer { drawing.close() }
        drawing.pointerDown(at: CGPoint(x: 200, y: 200))
        drawing.pointerUp()
        #expect(drawing.editor.editingID != nil)
        drawing.toggle()
        #expect(drawing.drawing.layers == [measured])
    }

    /// Nothing over a window is recorded with it, so the movie has to be told what was there and when.
    @Test func `A recorded window learns what was measured before and what was drawn in it`() async {
        let measured = Layer(content: .bounds(Screens.left))
        let drawing = await opened(.rectangle, [measured])
        defer { drawing.close() }
        var now: TimeInterval = 0
        drawing.start { now }
        now = 2
        drag(drawing, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 300, y: 250))
        while drawing.track.drawing(at: 2)?.layers.count != 2 { await Task.yield() }
        now = 4
        drawing.editor.removeAll()
        while drawing.track.drawing(at: 4)?.isEmpty != true { await Task.yield() }
        #expect(drawing.track.drawing(at: 0)?.layers == [measured])
        #expect(drawing.track.drawing(at: 1.9)?.layers == [measured])
        #expect(drawing.track.drawing(at: 3)?.layers.last?.content == .rectangle(CGRect(x: 200, y: 200, width: 100, height: 50)))
    }

    @Test func `The tools stay away from the recording where there is room, and on the screen where there isn't`() {
        let screen = CGRect(x: 0, y: 0, width: 1400, height: 900), size = CGSize(width: 500, height: 48)
        func place(_ area: CGRect) -> (control: CGRect, tools: CGRect) {
            let control = FloatingPanel.frame(of: CGSize(width: 420, height: 48), under: area, in: screen)
            return (control, FloatingPanel.frame(of: size, nextTo: control, avoiding: area, in: screen))
        }
        for area in [CGRect(x: 300, y: 300, width: 600, height: 400), CGRect(x: 300, y: 20, width: 600, height: 700), CGRect(x: 0, y: 70, width: 90, height: 60), screen] {
            let (control, tools) = place(area)
            #expect(screen.contains(tools) && !tools.intersects(control), "\(area)")
            #expect(area == screen || !tools.intersects(area) || control.minY < 60, "\(area)")
        }
    }
}
