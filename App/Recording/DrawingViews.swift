import AppKit
import Carbon.HIToolbox
import PixelKit

/// Shows what is drawn over a recording. It is part of the video, so nothing else belongs in it.
final class DrawingSheet: NSView {
    private let renderer: ShotRenderer
    private let canvas: CGRect
    private var drawing: Drawing?
    private var background: PixelBuffer?

    init(scale: CGFloat, size: CGSize) {
        renderer = ShotRenderer(scale: scale)
        canvas = CGRect(origin: .zero, size: size)
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var isFlipped: Bool { true }

    func show(_ drawing: Drawing, over background: PixelBuffer?) {
        let isEmptyStill = drawing.isEmpty && self.drawing?.isEmpty != false
        (self.drawing, self.background) = (drawing, background)
        if !isEmptyStill { needsDisplay = true }
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let drawing else { return }
        context.scaleBy(x: 1 / renderer.scale, y: 1 / renderer.scale)
        renderer.draw(drawing, canvas: canvas, over: background, in: context)
    }
}

/// Takes the pointer and the keyboard while somebody draws. Nothing in it is part of the video.
final class DrawingGlass: NSView {
    private let drawing: ScreenDrawing
    private var editor: EditorModel { drawing.editor }
    private var scale: CGFloat { editor.renderer.scale }
    private var writer: LayerWriter?

    init(_ drawing: ScreenDrawing) {
        self.drawing = drawing
        super.init(frame: .zero)
        setAccessibilityLabel(String(localized: "Drawing over the recording"))
        refresh()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    private func refresh() {
        withObservationTracking {
            _ = (editor.document, editor.editingID, editor.tool)
            updateWriter()
            window?.invalidateCursorRects(for: self)
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: - Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: editor.tool == .text ? .iBeam : .crosshair) }

    /// It usually is there already when this opens, and then nothing says so.
    func noticePointer() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(point) { drawing.pointerMoved(to: CGPoint(x: point.x * scale, y: point.y * scale)) }
    }

    private func location(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x * scale, y: point.y * scale)
    }

    override func mouseMoved(with event: NSEvent) { drawing.pointerMoved(to: location(event)) }
    override func mouseEntered(with event: NSEvent) { drawing.pointerMoved(to: location(event)) }
    override func mouseExited(with _: NSEvent) { drawing.pointerMoved(to: nil) }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        drawing.pointerDown(at: location(event))
    }

    override func mouseDragged(with event: NSEvent) {
        drawing.pointerDragged(to: location(event), isConstrained: event.modifierFlags.contains(.shift))
    }

    override func mouseUp(with event: NSEvent) { drawing.pointerUp(isConstrained: event.modifierFlags.contains(.shift)) }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Escape: drawing.toggle()
        case kVK_Delete, kVK_ForwardDelete: editor.removeLast()
        default:
            let key = event.charactersIgnoringModifiers?.lowercased().first
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return super.keyDown(with: event) }
            if let tool = ScreenDrawing.tools.first(where: { $0.key == key }) { return drawing.choose(tool) }
            if key == "u" { return drawing.changeUnit() }
            if key == "[" { return editor.sensitivity = editor.sensitivity.lower }
            if key == "]" { return editor.sensitivity = editor.sensitivity.higher }
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // While typing, these belong to the text field.
        guard window?.firstResponder === self, event.modifierFlags.contains(.command) else { return false }
        if [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)) {
            editor.removeAll()
            return true
        }
        guard event.charactersIgnoringModifiers?.lowercased() == "z" else { return super.performKeyEquivalent(with: event) }
        event.modifierFlags.contains(.shift) ? editor.redo() : editor.undo()
        return true
    }

    override func flagsChanged(with event: NSEvent) { drawing.keepsLongerSide = event.modifierFlags.contains(.shift) }

    // MARK: - Text

    private func updateWriter() {
        guard let area = editor.writingArea else {
            guard let writer else { return }
            self.writer = nil
            let hadKeyboard = writer.hasKeyboard
            writer.removeFromSuperview()
            if hadKeyboard { window?.makeFirstResponder(self) }
            return
        }
        let origin = CGPoint(x: area.frame.minX / scale, y: area.frame.minY / scale)
        if let writer { return writer.show(area, at: origin, scale: scale) }
        let writer = LayerWriter(editor.writtenText)
        // The words are drawn under it, where the video sees them.
        writer.showsWords = false
        writer.onChange = { [weak self] string in
            self?.editor.updateText(string)
            self?.updateWriter()
        }
        writer.onFinish = { [weak self] in self?.drawing.finishText() }
        self.writer = writer
        addSubview(writer)
        writer.show(area, at: origin, scale: scale)
        writer.takeKeyboard()
    }
}
