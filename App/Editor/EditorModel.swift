import AppKit
import Observation
import PixelKit

/// Edits one capture. Works in image pixels and knows nothing about views, zoom or files.
@Observable
final class EditorModel {
    enum Tool: String, CaseIterable, Identifiable {
        case select, crop, arrow, line, rectangle, ellipse, text, counter, highlight, freehand, redaction, spotlight, measure

        var id: Self { self }

        var key: Character {
            switch self {
            case .select: "v"
            case .crop: "c"
            case .arrow: "a"
            case .line: "l"
            case .rectangle: "r"
            case .ellipse: "o"
            case .text: "t"
            case .counter: "n"
            case .highlight: "h"
            case .freehand: "d"
            case .redaction: "x"
            case .spotlight: "s"
            case .measure: "m"
            }
        }
    }

    private enum Gesture {
        case create(Layer.ID)
        case move(Layer, from: CGPoint)
        case resize(Layer, handle: Int)
        case crop(from: CGPoint)
    }

    let image: CGImage
    let renderer: ShotRenderer
    /// The units this capture can be measured in. A dp needs the scale it was captured with.
    let rulers: [Ruler]
    private(set) var document: ShotDocument
    private(set) var selectedID: Layer.ID?
    /// The text layer being typed, if any.
    private(set) var editingID: Layer.ID?
    var tool = Tool.select {
        didSet {
            endText()
            if tool != .select { selectedID = nil }
        }
    }

    private(set) var style = Layer.Style()
    private var undoStack: [ShotDocument] = []
    private var redoStack: [ShotDocument] = []
    private var gesture: Gesture?
    /// The document when the gesture began, so a whole drag undoes in one step.
    @ObservationIgnored private var beforeGesture: ShotDocument?
    @ObservationIgnored private var pressPoint = CGPoint.zero
    @ObservationIgnored private(set) lazy var pixels = PixelBuffer(image)
    private var detector: EdgeDetector? { pixels.map { EdgeDetector(buffer: $0) } }

    init(image: CGImage, document: ShotDocument, renderer: ShotRenderer) {
        self.image = image
        self.document = document
        self.renderer = renderer
        rulers = [.pixels, Ruler(unit: .pt, pixelsPerUnit: Double(renderer.scale))]
            + (document.ruler.unit == .dp ? [document.ruler] : [])
    }

    var canvas: CGRect { CGRect(x: 0, y: 0, width: image.width, height: image.height) }
    var selected: Layer? { document.layers.first { $0.id == selectedID } }
    var editing: Layer? { document.layers.first { $0.id == editingID } }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private var hitSlop: CGFloat { 8 * renderer.scale }

    // MARK: - Pointer

    func begin(at point: CGPoint) {
        endText()
        beforeGesture = document
        pressPoint = point
        switch tool {
        case .select: beginSelection(at: point)
        case .crop: gesture = .crop(from: point)
        case .text:
            let size = renderer.textSize(for: style)
            let layer = Layer(content: .text("", origin: CGPoint(x: point.x, y: point.y - size / 2)), style: style)
            document.layers.append(layer)
            editingID = layer.id
        case .counter:
            insert(.counter(center: point, number: document.nextCounter))
            gesture = document.layers.last.map { .move($0, from: point) }
        case .measure:
            insert(.bounds(PixelRect(x: Int(point.x), y: Int(point.y), width: 0, height: 0)))
            gesture = document.layers.last.map { .create($0.id) }
        case .arrow, .line, .rectangle, .ellipse, .highlight, .freehand, .redaction, .spotlight:
            insert(content(from: point, to: point))
            gesture = document.layers.last.map { .create($0.id) }
        }
    }

    func drag(to point: CGPoint, constrained: Bool = false) {
        switch gesture {
        case let .create(id):
            guard let index = document.layers.firstIndex(where: { $0.id == id }) else { return }
            if case let .freehand(points) = document.layers[index].content {
                document.layers[index].content = .freehand(points + [point])
            } else {
                document.layers[index].content = content(from: pressPoint, to: constrained ? constrain(point) : point)
            }
        case let .move(layer, from):
            replace(layer.translated(by: CGVector(dx: point.x - from.x, dy: point.y - from.y)))
        case let .resize(layer, handle):
            replace(layer.movingHandle(handle, to: point))
        case let .crop(from):
            document.crop = pixels(CGRect(from: from, to: point))
        case nil: break
        }
    }

    /// While measuring, `constrained` keeps the longer side of a gap instead of the shorter one.
    func end(constrained: Bool = false) {
        defer { gesture = nil }
        if case let .create(id) = gesture, let layer = document.layers.first(where: { $0.id == id }) {
            finish(layer, constrained: constrained)
        }
        if case .crop = gesture, let crop = document.crop, crop.width < 8 || crop.height < 8 {
            document.crop = beforeGesture?.crop
        }
        guard editingID == nil else { return }
        recordChange()
    }

    // MARK: - Text

    func updateText(_ string: String) {
        guard let editing, case let .text(_, origin) = editing.content else { return }
        var layer = editing
        layer.content = .text(string, origin: origin)
        replace(layer)
    }

    func editText(_ id: Layer.ID) {
        guard let layer = document.layers.first(where: { $0.id == id }), case .text = layer.content else { return }
        beforeGesture = document
        gesture = nil
        selectedID = nil
        editingID = id
    }

    func endText() {
        guard let editing, case let .text(string, _) = editing.content else { return }
        editingID = nil
        if string.trimmingCharacters(in: .whitespaces).isEmpty {
            document.layers.removeAll { $0.id == editing.id }
        }
        recordChange()
    }

    // MARK: - Commands

    func setStyle(_ change: (inout Layer.Style) -> Void) {
        change(&style)
        guard var layer = selected ?? editing else { return }
        change(&layer.style)
        perform { $0.layers = $0.layers.map { $0.id == layer.id ? layer : $0 } }
    }

    /// Changes the style without adding undo steps, for sliders that report every value on the way.
    func previewStyle(_ change: (inout Layer.Style) -> Void) {
        change(&style)
        guard var layer = selected ?? editing else { return }
        if beforeGesture == nil { beforeGesture = document }
        change(&layer.style)
        replace(layer)
    }

    func setBackdrop(_ change: (inout Backdrop) -> Void) { perform { change(&$0.backdrop) } }

    func previewBackdrop(_ change: (inout Backdrop) -> Void) {
        if beforeGesture == nil { beforeGesture = document }
        change(&document.backdrop)
    }

    func commitPreview() {
        if editingID == nil { recordChange() }
    }

    func resetCrop() { perform { $0.crop = nil } }

    func setRuler(_ ruler: Ruler) { perform { $0.ruler = ruler } }

    func deleteSelected() {
        guard let selectedID else { return }
        perform { $0.layers.removeAll { $0.id == selectedID } }
        self.selectedID = nil
    }

    func nudgeSelected(dx: Int, dy: Int) {
        guard let selected else { return }
        let moved = selected.translated(by: CGVector(dx: dx, dy: dy))
        perform { $0.layers = $0.layers.map { $0.id == moved.id ? moved : $0 } }
    }

    func clearSelection() {
        endText()
        selectedID = nil
    }

    func undo() {
        endText()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(document)
        show(previous)
    }

    func redo() {
        endText()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        show(next)
    }

    // MARK: - Private

    private func beginSelection(at point: CGPoint) {
        if let selected, let handle = selected.handles.firstIndex(where: { hypot($0.x - point.x, $0.y - point.y) <= hitSlop }) {
            gesture = .resize(selected, handle: handle)
            return
        }
        // Topmost first, the way they are seen.
        let hit = document.layers.last { $0.contains(point, slop: hitSlop, renderer: renderer, canvas: canvas) }
        selectedID = hit?.id
        if let hit {
            style = hit.style
            gesture = .move(hit, from: point)
        }
    }

    private func finish(_ layer: Layer, constrained: Bool) {
        let frame = layer.frame(renderer: renderer, canvas: canvas)
        if case .bounds = layer.content {
            finishMeasure(layer, keepsLongerSide: constrained)
        } else if max(frame.width, frame.height) < 3 * renderer.scale {
            // A click with a drawing tool leaves nothing behind.
            document.layers.removeAll { $0.id == layer.id }
        }
    }

    /// A drag shrinks to the object inside it and a click measures the gap under the pointer.
    private func finishMeasure(_ layer: Layer, keepsLongerSide: Bool) {
        guard case let .bounds(rect) = layer.content else { return }
        var layer = layer
        if rect.width > 3, rect.height > 3 {
            layer.content = .bounds(detector?.object(in: rect) ?? rect)
            replace(layer)
        } else if let span = detector?.span(at: PixelPoint(x: Int(pressPoint.x), y: Int(pressPoint.y))) {
            layer.content = .distance(across: span, along: keepsLongerSide ? span.shorterAxis.other : span.shorterAxis)
            replace(layer)
        } else {
            document.layers.removeAll { $0.id == layer.id }
        }
    }

    private func content(from: CGPoint, to: CGPoint) -> Layer.Content {
        let rect = CGRect(from: from, to: to)
        return switch tool {
        case .arrow: .arrow(from: from, to: to)
        case .line: .line(from: from, to: to)
        case .rectangle: .rectangle(rect)
        case .ellipse: .ellipse(rect)
        case .highlight: .highlight(rect)
        case .redaction: .redaction(rect.integral)
        case .spotlight: .spotlight(rect)
        case .freehand: .freehand([from])
        case .measure: .bounds(pixels(rect) ?? PixelRect(x: Int(from.x), y: Int(from.y), width: 0, height: 0))
        case .select, .crop, .text, .counter: preconditionFailure("\(tool) does not draw shapes")
        }
    }

    /// Straight lines lock to 45° steps and everything else to squares.
    private func constrain(_ point: CGPoint) -> CGPoint {
        let dx = point.x - pressPoint.x
        let dy = point.y - pressPoint.y
        if tool == .arrow || tool == .line {
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(dx, dy)
            return CGPoint(x: pressPoint.x + cos(angle) * length, y: pressPoint.y + sin(angle) * length)
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: pressPoint.x + (dx < 0 ? -side : side), y: pressPoint.y + (dy < 0 ? -side : side))
    }

    private func pixels(_ rect: CGRect) -> PixelRect? {
        PixelRect(rect.integral).intersection(PixelRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    private func insert(_ content: Layer.Content) { document.layers.append(Layer(content: content, style: style)) }

    private func replace(_ layer: Layer) {
        guard let index = document.layers.firstIndex(where: { $0.id == layer.id }) else { return }
        document.layers[index] = layer
    }

    private func perform(_ change: (inout ShotDocument) -> Void) {
        if beforeGesture == nil { beforeGesture = document }
        change(&document)
        // Text being typed stays part of the same undo step.
        if editingID == nil { recordChange() }
    }

    private func recordChange() {
        defer { beforeGesture = nil }
        guard let beforeGesture, beforeGesture != document else { return }
        undoStack.append(beforeGesture)
        redoStack = []
    }

    private func show(_ document: ShotDocument) {
        self.document = document
        if selected == nil { selectedID = nil }
    }
}
