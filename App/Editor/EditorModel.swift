import AppKit
import Observation
import PixelKit

/// Edits one capture. Works in image pixels and knows nothing about views, zoom or files.
@Observable
final class EditorModel {
    enum Tool: String, CaseIterable, Identifiable {
        case select, crop, arrow, line, rectangle, ellipse, text, counter, highlight, freehand, redaction, spotlight, loupe, measure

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
            case .loupe: "z"
            case .measure: "m"
            }
        }
    }

    private enum Gesture {
        case create(Layer.ID)
        case move([Layer], from: CGPoint)
        case resize(Layer, handle: Int)
        case select(from: CGPoint, adding: Set<Layer.ID>)
        case crop(from: CGPoint)
    }

    let image: CGImage
    let renderer: ShotRenderer
    /// The units this capture can be measured in. A dp needs the scale it was captured with.
    let rulers: [Ruler]
    private(set) var document: ShotDocument
    private(set) var selection: Set<Layer.ID> = []
    /// The layer whose text or note is being typed, if any.
    private(set) var editingID: Layer.ID?
    /// Drawn while the pointer selects everything inside of it.
    private(set) var selectionArea: CGRect?
    /// What the arrow being drawn would attach to.
    private(set) var attachingID: Layer.ID?
    var tool = Tool.select {
        didSet {
            endText()
            if tool != .select { selection = [] }
            if tool == .redaction { privacy?.start() }
        }
    }

    /// The style of what is drawn next.
    private(set) var style: Layer.Style
    /// Redactions have a look of their own, because a filled rectangle says nothing about how people like to cover things.
    private(set) var redactionLook: Layer.RedactionLook
    /// What could be covered. Shown while the tool for that is chosen.
    let privacy: PrivacyReview?
    private var undoStack: [ShotDocument] = []
    private var redoStack: [ShotDocument] = []
    private var gesture: Gesture?
    /// The document when the gesture began, so a whole drag undoes in one step.
    @ObservationIgnored private var beforeGesture: ShotDocument?
    @ObservationIgnored private var pressPoint = CGPoint.zero
    @ObservationIgnored private var ground: (pictures: [Layer], pixels: PixelBuffer?)?
    var detector: EdgeDetector? { pixels.map { EdgeDetector(buffer: $0, sensitivity: sensitivity) } }
    /// Which edges stop a measurement.
    var sensitivity = EdgeDetector.Sensitivity.medium { didSet { onSensitivity?(sensitivity) } }
    @ObservationIgnored var onSensitivity: ((EdgeDetector.Sensitivity) -> Void)?

    /// Whether the text being typed chooses its own width, until it reaches the edge of the picture.
    @ObservationIgnored private var fitsWords = false
    /// One of many selected layers that was pressed. Without a drag, it becomes the only one.
    @ObservationIgnored private var pressedID: Layer.ID?

    init(
        image: CGImage, document: ShotDocument, renderer: ShotRenderer, style: Layer.Style = Layer.Style(),
        redactionLook: Layer.RedactionLook = .pixelated, privacy: PrivacyReview? = nil
    ) {
        self.image = image
        self.document = document
        self.renderer = renderer
        self.style = style
        self.redactionLook = redactionLook
        self.privacy = privacy
        rulers = [.pixels, Ruler(unit: .pt, pixelsPerUnit: Double(renderer.scale))]
            + (document.ruler.unit == .dp ? [document.ruler] : [])
    }

    /// The capture and the pictures on it, which is what gets measured and covered.
    var pixels: PixelBuffer? {
        let pictures = document.pictures
        if let ground, ground.pictures == pictures { return ground.pixels }
        let pixels = PixelBuffer(renderer.pasting(pictures, onto: image))
        ground = (pictures, pixels)
        return pixels
    }

    /// Measures something else from now on, for drawing over a screen that changes. Nil while there is nothing to look at.
    func look(at pixels: PixelBuffer?) { ground = (document.pictures, pixels) }

    var canvas: CGRect { CGRect(x: 0, y: 0, width: image.width, height: image.height) }
    var selectedLayers: [Layer] { document.layers.filter { selection.contains($0.id) } }
    /// The selected layer when there is exactly one.
    var selected: Layer? { selection.count == 1 ? selectedLayers.first : nil }
    var editing: Layer? { document.layers.first { $0.id == editingID } }
    /// What the controls for style change.
    var styled: Layer? { editing ?? selectedLayers.last }
    var noteFrames: [Layer.ID: CGRect] { renderer.noteFrames(of: document.layers, ruler: document.ruler, canvas: canvas) }
    /// Where the words being typed go.
    var writingArea: WritingArea? {
        editing.flatMap { renderer.writingArea(for: $0, among: document.layers, ruler: document.ruler, canvas: canvas) }
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private var hitSlop: CGFloat { 8 * renderer.scale }
    private var visibleArea: CGRect { document.crop?.cgRect ?? canvas }

    /// Topmost first, the way they are seen. Notes are above everything.
    func layer(at point: CGPoint) -> Layer? {
        let notes = noteFrames
        return document.layers.last { notes[$0.id]?.contains(point) == true }
            ?? document.layers.last { $0.contains(point, slop: hitSlop, renderer: renderer, canvas: canvas) }
    }

    // MARK: - Pointer

    /// `extending` keeps what is already selected.
    func begin(at point: CGPoint, extending: Bool = false) {
        endText()
        beforeGesture = document
        pressPoint = point
        // Next to something just measured there is usually another thing to measure.
        if tool != .measure, let selected, let handle = handle(of: selected, at: point) {
            gesture = .resize(selected, handle: handle)
            return
        }
        switch tool {
        case .select: beginSelection(at: point, extending: extending)
        case .crop: gesture = .crop(from: point)
        case .text:
            if let layer = layer(at: point), case .text = layer.content { return write(layer.id) }
            writeText(at: point)
        case .counter:
            insert(.counter(center: point, number: document.nextCounter))
            gesture = .move(selectedLayers, from: point)
        case .measure:
            insert(.bounds(PixelRect(x: Int(point.x), y: Int(point.y), width: 0, height: 0)))
            gesture = selected.map { .create($0.id) }
        case .arrow, .line, .rectangle, .ellipse, .highlight, .freehand, .redaction, .spotlight, .loupe:
            insert(content(from: point, to: point))
            gesture = selected.map { .create($0.id) }
            if var layer = selected, layer.ends != nil {
                layer.start = anchor(at: point, for: layer)
                replace([layer])
            }
        }
    }

    /// `attaching` is off while people hold a key to put an arrow next to something without tying it.
    func drag(to point: CGPoint, constrained: Bool = false, attaching: Bool = true) {
        pressedID = nil
        switch gesture {
        case let .create(id):
            guard var layer = document.layers.first(where: { $0.id == id }) else { return }
            if case let .freehand(points) = layer.content {
                layer.content = .freehand(points + [point])
            } else {
                let point = constrained ? constrain(point) : point
                layer.content = content(from: pressPoint, to: point)
                layer.end = attaching ? anchor(at: point, for: layer) : nil
                if !attaching { layer.start = nil }
                attachingID = layer.end?.layer
            }
            replace([layer])
        case let .move(layers, from):
            let moved = Set(layers.map(\.id))
            let delta = CGVector(dx: point.x - from.x, dy: point.y - from.y)
            replace(layers.map { layer in
                var layer = layers.count == 1 ? layer.pulled(by: delta, from: from) : layer.translated(by: delta)
                // Dragging an arrow away from what holds it lets go.
                if let start = layer.start, !moved.contains(start.layer) { layer.start = nil }
                if let end = layer.end, !moved.contains(end.layer) { layer.end = nil }
                return layer
            })
        case let .resize(layer, handle):
            var changed = layer.movingHandle(handle, to: point, renderer: renderer)
            // The third one only bends it.
            if layer.ends != nil, handle < 2 {
                let anchor = attaching ? anchor(at: point, for: layer) : nil
                if handle == 0 { changed.start = anchor } else { changed.end = anchor }
                attachingID = anchor?.layer
            }
            replace([changed])
        case let .select(from, adding):
            let area = CGRect(from: from, to: point)
            selectionArea = area
            selection = adding.union(document.layers.filter { layer in
                // A pixel of room, because a straight line has no area to touch.
                let frame = layer.frame(renderer: renderer, canvas: canvas).insetBy(dx: -0.5, dy: -0.5)
                return frame.intersects(area) && !frame.contains(area)
            }.map(\.id))
        case let .crop(from):
            document.crop = pixels(CGRect(from: from, to: point))
        case nil: break
        }
    }

    /// While measuring, `constrained` keeps the longer side of a gap instead of the shorter one.
    func end(constrained: Bool = false) {
        defer {
            gesture = nil
            selectionArea = nil
            attachingID = nil
        }
        if case let .create(id) = gesture, let layer = document.layers.first(where: { $0.id == id }) {
            finish(layer, constrained: constrained)
        }
        if case .crop = gesture, let crop = document.crop, crop.width < 8 || crop.height < 8 {
            document.crop = beforeGesture?.crop
        }
        if let pressedID { selection = [pressedID] }
        pressedID = nil
        guard editingID == nil else { return }
        recordChange()
    }

    // MARK: - Text

    /// What the person sees in the text or the note being typed.
    var writtenText: String {
        guard let editing else { return "" }
        let string = if case let .text(string, _) = editing.content { string } else { editing.label ?? "" }
        return string == Self.blank ? "" : string
    }

    /// Something to measure while there are no words yet.
    private static let blank = " "

    func writeText(at point: CGPoint) {
        endText()
        beforeGesture = document
        let size = renderer.textSize(for: style)
        // Next to the edge there would be no room for a single word.
        let x = max(visibleArea.minX, min(point.x, visibleArea.maxX - size * 6))
        let layer = Layer(content: .text(Self.blank, origin: CGPoint(x: x, y: point.y - size / 2)), style: style)
        document.layers.append(layer)
        fitsWords = true
        selection = []
        editingID = layer.id
    }

    /// Types in the text of a layer, or in the note of one that isn't a text.
    func write(_ id: Layer.ID) {
        endText()
        guard var layer = document.layers.first(where: { $0.id == id }) else { return }
        beforeGesture = document
        gesture = nil
        if case .text = layer.content {
            fitsWords = layer.width == nil
        } else {
            guard layer.takesNote else { return }
            layer.label = layer.label ?? Self.blank
            replace([layer])
        }
        selection = []
        editingID = id
    }

    func updateText(_ string: String) {
        guard var layer = editing else { return }
        // A line that was just started has to count, or the text would jump when its first letter comes.
        let string = string.isEmpty || string.hasSuffix("\n") ? string + Self.blank : string
        if case let .text(_, origin) = layer.content {
            layer.content = .text(string, origin: origin)
            if fitsWords {
                layer.width = nil
                let room = visibleArea.maxX - origin.x - 8 * renderer.scale
                if layer.frame(renderer: renderer, canvas: canvas).width > room { layer.width = room }
            }
        } else {
            layer.label = string
        }
        replace([layer])
    }

    func endText() {
        guard var layer = editing else { return }
        editingID = nil
        if case let .text(string, origin) = layer.content {
            let words = string.trimmed
            layer.content = .text(words, origin: origin)
            replace([layer])
            if words.isEmpty { document.layers.removeAll { $0.id == layer.id } }
        } else {
            layer.label = layer.label?.trimmed
            if layer.label?.isEmpty == true { layer.label = nil }
            replace([layer])
        }
        selection = document.layers.contains { $0.id == layer.id } ? [layer.id] : []
        recordChange()
    }

    // MARK: - Commands

    func setStyle(_ change: (inout Layer.Style) -> Void) {
        change(&style)
        perform { document in
            for index in document.layers.indices where isStyled(document.layers[index].id) {
                change(&document.layers[index].style)
            }
        }
    }

    // MARK: - Pictures

    /// Puts a picture on the capture, in the middle of what is seen unless there is a better place.
    func paste(_ picture: CGImage, scale: CGFloat, at point: CGPoint? = nil) throws {
        endText()
        let center = point ?? CGPoint(x: visibleArea.midX, y: visibleArea.midY)
        let layer = try Layer(content: .picture(PastedPicture(
            picture, enlargement: renderer.scale / scale, center: center, in: visibleArea
        )))
        perform { $0.layers.append(layer) }
        tool = .select
        selection = [layer.id]
    }

    /// Whether there was something on the selected picture that stood out.
    func removeBackground() async throws -> Bool {
        guard let id = selected?.id, case let .picture(picture) = selected?.content else { return false }
        guard var cut = try await picture.withoutBackground() else { return false }
        perform { document in
            // It may have been moved in the meantime, or be gone.
            guard let index = document.layers.firstIndex(where: { $0.id == id }), case let .picture(now) = document.layers[index].content else { return }
            cut.frame = now.frame
            document.layers[index].content = .picture(cut)
        }
        return true
    }

    // MARK: - Covering

    /// Without what is covered already, whoever did it. Undoing brings it back.
    var suggestions: [PrivacyReview.Suggestion] {
        let covered = document.redactions
        return privacy?.suggestions.filter { suggestion in
            !suggestion.item.rects.allSatisfy { rect in covered.contains { $0.contains(rect.cgRect) } }
        } ?? []
    }

    /// The suggestion that a click with the tool for covering takes.
    func suggestion(at point: CGPoint) -> PrivacyReview.Suggestion? {
        guard tool == .redaction else { return nil }
        return suggestions.last { $0.item.rects.contains { cover(for: $0).contains(point) } }
    }

    func cover(_ suggestions: [PrivacyReview.Suggestion]) {
        guard !suggestions.isEmpty else { return }
        perform { document in
            document.layers += suggestions.flatMap(\.item.rects).map { rect in
                Layer(content: .redaction(cover(for: rect)), style: redactionStyle)
            }
        }
    }

    func cover(for rect: PixelRect) -> CGRect { rect.cover(in: PixelRect(canvas)).cgRect }

    /// Changes what is covered next and the ones that are selected.
    func setRedactionLook(_ look: Layer.RedactionLook) {
        redactionLook = look
        perform { document in
            for index in document.layers.indices where selection.contains(document.layers[index].id) && document.layers[index].isRedaction {
                document.layers[index].style.redaction = look
            }
        }
    }

    private var redactionStyle: Layer.Style { Layer.Style(redaction: redactionLook) }

    /// Changes the style without adding undo steps, for sliders that report every value on the way.
    func previewStyle(_ change: (inout Layer.Style) -> Void) {
        change(&style)
        if beforeGesture == nil { beforeGesture = document }
        replace(document.layers.filter { isStyled($0.id) }.map { layer in
            var layer = layer
            change(&layer.style)
            return layer
        })
    }

    private func isStyled(_ id: Layer.ID) -> Bool { editingID.map { $0 == id } ?? selection.contains(id) }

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

    /// Puts what a script wrote on the picture, as one step.
    func apply(_ annotations: [Annotation]) throws {
        var changed = document
        try changed.apply(annotations, to: renderer.pasting(document.layers, onto: image), renderer: renderer)
        // The text being typed may be one of those that go away.
        if let editingID, !changed.layers.contains(where: { $0.id == editingID }) { endText() }
        perform { $0 = changed }
    }

    func deleteSelected() {
        guard !selection.isEmpty else { return }
        perform { $0.layers.removeAll { selection.contains($0.id) } }
        selection = []
    }

    func removeLast() {
        guard !document.layers.isEmpty else { return }
        clearSelection()
        perform { $0.layers.removeLast() }
    }

    func removeAll() {
        clearSelection()
        perform { $0.layers = [] }
    }

    func duplicateSelected() {
        let originals = selectedLayers
        guard !originals.isEmpty else { return }
        let ids = Dictionary(uniqueKeysWithValues: originals.map { ($0.id, UUID()) })
        let step = 16 * renderer.scale
        let copies = originals.map { original in
            var copy = original.translated(by: CGVector(dx: step, dy: step))
            copy.id = ids[original.id] ?? UUID()
            copy.name = nil
            // Copied together, an arrow and its target stay a pair of their own.
            copy.start = copy.start.flatMap { anchor in ids[anchor.layer].map { Layer.Anchor(layer: $0, place: anchor.place) } }
            copy.end = copy.end.flatMap { anchor in ids[anchor.layer].map { Layer.Anchor(layer: $0, place: anchor.place) } }
            return copy
        }
        perform { $0.layers += copies }
        selection = Set(copies.map(\.id))
    }

    func selectAll() {
        endText()
        tool = .select
        selection = Set(document.layers.map(\.id))
    }

    /// In front of everything else, or behind it.
    func arrangeSelected(inFront: Bool) {
        let moved = selectedLayers
        guard !moved.isEmpty else { return }
        perform { document in
            document.layers.removeAll { selection.contains($0.id) }
            document.layers.insert(contentsOf: moved, at: inFront ? document.layers.endIndex : 0)
        }
    }

    func nudgeSelected(dx: Int, dy: Int) {
        perform { document in
            for index in document.layers.indices where selection.contains(document.layers[index].id) {
                document.layers[index] = document.layers[index].translated(by: CGVector(dx: dx, dy: dy))
            }
        }
    }

    func clearSelection() {
        endText()
        selection = []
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

    private func handle(of layer: Layer, at point: CGPoint) -> Int? {
        layer.handles(renderer: renderer).firstIndex { hypot($0.x - point.x, $0.y - point.y) <= hitSlop }
    }

    private func beginSelection(at point: CGPoint, extending: Bool) {
        guard let hit = layer(at: point) else {
            if !extending { selection = [] }
            gesture = .select(from: point, adding: selection)
            return
        }
        if extending {
            selection.formSymmetricDifference([hit.id])
        } else if selection.contains(hit.id) {
            pressedID = hit.id
        } else {
            selection = [hit.id]
        }
        guard selection.contains(hit.id) else { return }
        gesture = .move(selectedLayers, from: point)
    }

    /// What is under the end of an arrow, and where exactly it was put.
    private func anchor(at point: CGPoint, for layer: Layer) -> Layer.Anchor? {
        let slop = hitSlop
        guard let target = document.layers.last(where: { candidate in
            candidate.id != layer.id && candidate.holdsArrows
                && candidate.frame(renderer: renderer, canvas: canvas).insetBy(dx: -slop, dy: -slop).contains(point)
        }) else { return nil }
        let frame = target.frame(renderer: renderer, canvas: canvas)
        guard frame.width > 0, frame.height > 0 else { return nil }
        return Layer.Anchor(layer: target.id, place: CGPoint(
            x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height
        ))
    }

    private func finish(_ layer: Layer, constrained: Bool) {
        let frame = layer.frame(renderer: renderer, canvas: canvas)
        if case .bounds = layer.content {
            finishMeasure(layer, keepsLongerSide: constrained)
        } else if max(frame.width, frame.height) < 3 * renderer.scale {
            // A click with a drawing tool leaves nothing behind, except where there is something to cover.
            document.layers.removeAll { $0.id == layer.id }
            if layer.isRedaction, let suggestion = suggestion(at: pressPoint) { cover([suggestion]) }
        } else if case let .loupe(loupe) = layer.content {
            var layer = layer
            layer.content = .loupe(loupe.opened(in: visibleArea))
            replace([layer])
        }
        selection.formIntersection(document.layers.map(\.id))
    }

    /// A drag shrinks to the object inside it and a click measures the gap under the pointer.
    private func finishMeasure(_ layer: Layer, keepsLongerSide: Bool) {
        guard case let .bounds(rect) = layer.content else { return }
        var layer = layer
        if rect.width > 3, rect.height > 3 {
            layer.content = .bounds(detector?.object(in: rect) ?? rect)
            replace([layer])
        } else if let span = detector?.span(at: PixelPoint(x: Int(pressPoint.x), y: Int(pressPoint.y))) {
            layer.content = .distance(across: span, along: keepsLongerSide ? span.shorterAxis.other : span.shorterAxis)
            replace([layer])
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
        case .loupe: .loupe(Loupe(rect))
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

    private func insert(_ content: Layer.Content) {
        var layer = Layer(content: content, style: style, accent: tool == .measure ? .current : nil)
        if layer.isRedaction { layer.style = redactionStyle }
        document.layers.append(layer)
        selection = [layer.id]
    }

    private func replace(_ layers: [Layer]) {
        for layer in layers {
            guard let index = document.layers.firstIndex(where: { $0.id == layer.id }) else { continue }
            document.layers[index] = layer
        }
        document.followAnchors(renderer: renderer, canvas: canvas)
    }

    private func perform(_ change: (inout ShotDocument) -> Void) {
        if beforeGesture == nil { beforeGesture = document }
        change(&document)
        document.settlePictures()
        document.followAnchors(renderer: renderer, canvas: canvas)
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
        selection.formIntersection(document.layers.map(\.id))
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
