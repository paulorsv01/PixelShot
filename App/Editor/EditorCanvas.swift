import AppKit
import Carbon.HIToolbox
import PixelKit
import SwiftUI

/// The zoomable drawing area of the editor.
struct EditorCanvas: NSViewRepresentable {
    let session: EditorSession

    func makeNSView(context _: Context) -> EditorScrollView { EditorScrollView(session: session) }
    func updateNSView(_: EditorScrollView, context _: Context) {}
}

final class EditorScrollView: NSScrollView {
    private let canvas: EditorCanvasView
    private var fitsAutomatically = true

    init(session: EditorSession) {
        canvas = EditorCanvasView(session: session)
        super.init(frame: .zero)
        contentView = CenteringClipView()
        documentView = canvas
        backgroundColor = .underPageBackgroundColor
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        // Room for the bar with the drag handle, which floats over the bottom edge.
        additionalSafeAreaInsets.bottom = 60
        allowsMagnification = true
        minMagnification = 0.05
        maxMagnification = 16
        canvas.onResize = { [weak self] in self?.fitIfNeeded() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(userZoomed), name: NSScrollView.didEndLiveMagnifyNotification, object: self
        )
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    @objc private func userZoomed() { fitsAutomatically = false }

    override func layout() {
        super.layout()
        fitIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.initialFirstResponder = canvas
        window?.makeFirstResponder(canvas)
    }

    /// The image fits between the toolbar, the sidebar and the bottom bar, and slides under them when zoomed in.
    private func fitIfNeeded() {
        let margin: CGFloat = 24
        let width = bounds.width - contentInsets.left - contentInsets.right - margin * 2
        let height = bounds.height - contentInsets.top - contentInsets.bottom - margin * 2
        guard fitsAutomatically, canvas.frame.width > 0, width > 50, height > 50 else { return }
        // A long scrolling capture would be unreadable if it had to fit from top to bottom.
        let isTall = canvas.frame.height > canvas.frame.width * 3
        let fitWidth = width / canvas.frame.width
        let fit = min(1, isTall ? fitWidth : min(fitWidth, height / canvas.frame.height))
        if abs(magnification - fit) > 0.001 { magnification = fit }
    }
}

/// Keeps the image in the middle of the uncovered area while it is smaller than that area.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let documentView else { return rect }
        let insets = contentInsets
        let width = rect.width - insets.left - insets.right
        let height = rect.height - insets.top - insets.bottom
        if width > documentView.frame.width { rect.origin.x = documentView.frame.midX - width / 2 - insets.left }
        if height > documentView.frame.height { rect.origin.y = documentView.frame.midY - height / 2 - insets.top }
        return rect
    }
}

final class EditorCanvasView: NSView {
    var onResize: (() -> Void)?
    private let session: EditorSession
    private var model: EditorModel { session.model }
    private var scale: CGFloat { model.renderer.scale }
    private var writer: LayerWriter?
    private var base: (key: BaseKey, image: CGImage)?

    /// Everything the picture under the layers depends on.
    private struct BaseKey: Equatable {
        let crop: PixelRect?
        let backdrop: Backdrop
        let hasWallpaper: Bool
    }

    init(session: EditorSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        refresh()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private func refresh() {
        withObservationTracking {
            let size = layout.canvas
            _ = (model.document, model.selection, model.selectionArea, model.attachingID, model.editingID, model.tool, session.wallpaper)
            let frame = CGSize(width: size.width / scale, height: size.height / scale)
            if self.frame.size != frame {
                setFrameSize(frame)
                onResize?()
            }
            updateWriter()
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: - Drawing

    private var isCropping: Bool { model.tool == .crop }

    /// While cropping, the whole capture is visible and the backdrop steps aside.
    private var visibleDocument: ShotDocument {
        var document = model.document
        document.layers = []
        if isCropping {
            document.crop = nil
            document.backdrop.fill = .none
        }
        return document
    }

    private var layout: ShotRenderer.Layout {
        model.renderer.layout(imageWidth: model.image.width, imageHeight: model.image.height, document: visibleDocument)
    }

    /// From image pixels to pixels of the finished picture.
    private var offset: CGPoint {
        let crop = visibleDocument.crop
        return CGPoint(x: layout.content.minX - CGFloat(crop?.x ?? 0), y: layout.content.minY - CGFloat(crop?.y ?? 0))
    }

    private func baseImage() -> CGImage? {
        let document = visibleDocument
        let key = BaseKey(crop: document.crop, backdrop: document.backdrop, hasWallpaper: session.wallpaper != nil)
        if let base, base.key == key { return base.image }
        let image = model.renderer.render(model.image, document: document, wallpaper: session.wallpaper)
        base = image.map { (key, $0) }
        return image
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let base = baseImage() else { return }
        if model.document.backdrop.fill == .transparent, !isCropping { drawCheckerboard(context) }
        context.saveGState()
        context.scaleBy(x: 1 / scale, y: 1 / scale)
        context.saveGState()
        context.translateBy(x: 0, y: layout.canvas.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(base, in: CGRect(origin: .zero, size: layout.canvas))
        context.restoreGState()

        context.saveGState()
        let radius = layout.cornerRadius
        context.addPath(CGPath(roundedRect: layout.content, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.translateBy(x: offset.x, y: offset.y)
        let layers = model.document.layers
        let background = layers.contains(where: \.isMeasurement) ? model.pixels : nil
        model.renderer.drawLayers(
            layers, ruler: model.document.ruler, canvas: model.canvas, over: background, writing: model.editingID, in: context
        )
        context.restoreGState()

        context.translateBy(x: offset.x, y: offset.y)
        if isCropping { drawCrop(context) }
        drawSelection(context)
        context.restoreGState()
    }

    /// One screen point, whatever the zoom.
    private var hairline: CGFloat { scale / max(enclosingScrollView?.magnification ?? 1, 0.05) }

    private func drawSelection(_ context: CGContext) {
        let unit = hairline
        func outline(_ layer: Layer, distance: CGFloat) {
            let frame = layer.frame(renderer: model.renderer, canvas: model.canvas).insetBy(dx: -distance * unit, dy: -distance * unit)
            context.addPath(CGPath(roundedRect: frame, cornerWidth: 3 * unit, cornerHeight: 3 * unit, transform: nil))
            context.strokePath()
        }
        context.setStrokeColor(LayerColor.yellow.cgColor)
        context.setLineWidth(1.5 * unit)
        let layers = model.selectedLayers
        let handles = layers.count == 1 ? layers[0].handles(renderer: model.renderer) : []
        // The corners or the ends already show where a shape is.
        for layer in layers where handles.count < 2 { outline(layer, distance: 4) }
        for handle in handles {
            let circle = CGRect(x: handle.x - 5 * unit, y: handle.y - 5 * unit, width: 10 * unit, height: 10 * unit)
                .offsetBy(dx: handles.count == 1 ? 4 * unit : 0, dy: 0)
            context.setFillColor(LayerColor.yellow.cgColor)
            context.fillEllipse(in: circle)
            context.setStrokeColor(LayerColor.black.cgColor)
            context.strokeEllipse(in: circle)
        }
        if let target = model.document.layers.first(where: { $0.id == model.attachingID }) {
            context.setStrokeColor(LayerColor.yellow.cgColor)
            context.setLineWidth(2.5 * unit)
            outline(target, distance: 5)
        }
        if let area = model.selectionArea {
            context.setFillColor(LayerColor.yellow.cgColor.copy(alpha: 0.12) ?? LayerColor.yellow.cgColor)
            context.fill(area)
            context.setStrokeColor(LayerColor.yellow.cgColor)
            context.setLineWidth(unit)
            context.stroke(area)
        }
    }

    private func drawCrop(_ context: CGContext) {
        guard let crop = model.document.crop?.cgRect else { return }
        let path = CGMutablePath()
        path.addRect(model.canvas)
        path.addRect(crop)
        context.addPath(path)
        context.setFillColor(CGColor(gray: 0, alpha: 0.55))
        context.fillPath(using: .evenOdd)
        context.setStrokeColor(LayerColor.yellow.cgColor)
        context.setLineWidth(1.5 * hairline)
        context.stroke(crop)
    }

    private func drawCheckerboard(_ context: CGContext) {
        let side: CGFloat = 10
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        context.setFillColor(CGColor(gray: 0.82, alpha: 1))
        for row in 0 ... Int(bounds.height / side) {
            for column in stride(from: row % 2, through: Int(bounds.width / side), by: 2) {
                context.fill(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side))
            }
        }
    }

    // MARK: - Pointer

    private func location(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x * scale - offset.x, y: point.y * scale - offset.y)
    }

    override func mouseDown(with event: NSEvent) {
        // The click that ends a text only does that, and the pointer is free to pick what comes next.
        let wasWriting = model.editingID != nil
        window?.makeFirstResponder(self)
        if wasWriting { finishWriting() }
        let point = location(event)
        if event.clickCount == 2, model.tool == .select { return write(at: point) }
        model.begin(at: point, extending: event.modifierFlags.contains(.shift))
    }

    /// On a layer, its text or its note. Anywhere else, a new text.
    private func write(at point: CGPoint) {
        guard let layer = model.layer(at: point) else { return model.writeText(at: point) }
        model.write(layer.id)
    }

    override func mouseDragged(with event: NSEvent) {
        model.drag(
            to: location(event), constrained: event.modifierFlags.contains(.shift),
            attaching: !event.modifierFlags.contains(.command)
        )
        autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) { model.end(constrained: event.modifierFlags.contains(.shift)) }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isCropping, let layer = model.layer(at: location(event)) else { return nil }
        if model.editingID != nil { finishWriting() }
        if !model.selection.contains(layer.id) {
            model.tool = .select
            model.begin(at: location(event))
            model.end()
        }
        let menu = NSMenu()
        // The keys teach the shortcuts, which the canvas handles by itself.
        func add(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = self
            menu.addItem(item)
        }
        if let noteTitle {
            add(noteTitle, #selector(writeOnSelected), "\r", [])
            menu.addItem(.separator())
        }
        add(String(localized: "Duplicate"), #selector(duplicateSelected), "d")
        add(String(localized: "Bring to Front"), #selector(bringSelectedToFront), "]")
        add(String(localized: "Send to Back"), #selector(sendSelectedToBack), "[")
        menu.addItem(.separator())
        add(String(localized: "Delete"), #selector(deleteSelected), "\u{8}", [])
        return menu
    }

    @objc private func writeOnSelected() { model.selected.map { model.write($0.id) } }
    @objc private func duplicateSelected() { model.duplicateSelected() }
    @objc private func bringSelectedToFront() { model.arrangeSelected(inFront: true) }
    @objc private func sendSelectedToBack() { model.arrangeSelected(inFront: false) }
    @objc private func deleteSelected() { model.deleteSelected() }

    private var noteTitle: String? {
        guard let selected = model.selected else { return nil }
        if case .text = selected.content { return String(localized: "Edit Text") }
        guard selected.takesNote else { return nil }
        return selected.label == nil ? String(localized: "Add Note") : String(localized: "Edit Note")
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: model.tool == .select ? .arrow : model.tool == .text ? .iBeam : .crosshair)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let step = event.modifierFlags.contains(.shift) ? 10 : 1
        switch Int(event.keyCode) {
        case kVK_Delete, kVK_ForwardDelete: model.deleteSelected()
        case kVK_Escape: model.selection.isEmpty ? (model.tool = .select) : model.clearSelection()
        case kVK_LeftArrow: model.nudgeSelected(dx: -step, dy: 0)
        case kVK_RightArrow: model.nudgeSelected(dx: step, dy: 0)
        case kVK_UpArrow: model.nudgeSelected(dx: 0, dy: -step)
        case kVK_DownArrow: model.nudgeSelected(dx: 0, dy: step)
        case kVK_Return where isCropping: model.tool = .select
        case kVK_Return: model.selected.map { model.write($0.id) }
        default:
            let key = event.charactersIgnoringModifiers?.lowercased().first
            if event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
                if let tool = EditorModel.Tool.allCases.first(where: { $0.key == key }) { return model.tool = tool }
                if key == "b" { return session.toggleBackdrop() }
            }
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // While typing, these belong to the text field.
        guard window?.firstResponder === self, event.modifierFlags.contains(.command) else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "z": event.modifierFlags.contains(.shift) ? model.redo() : model.undo()
        case "c": session.copy()
        case "s": session.save()
        case "a": model.selectAll()
        case "d": model.duplicateSelected()
        case "]": model.arrangeSelected(inFront: true)
        case "[": model.arrangeSelected(inFront: false)
        case "=", "+": zoom(by: 1.25)
        case "-": zoom(by: 0.8)
        case "0": enclosingScrollView?.animator().magnification = 1
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    private func zoom(by factor: CGFloat) {
        guard let scrollView = enclosingScrollView else { return }
        scrollView.animator().magnification = scrollView.magnification * factor
    }

    // MARK: - Text

    private func updateWriter() {
        guard let area = model.writingArea else {
            guard let writer else { return }
            self.writer = nil
            let hadKeyboard = writer.hasKeyboard
            writer.removeFromSuperview()
            if hadKeyboard { window?.makeFirstResponder(self) }
            return
        }
        let origin = CGPoint(x: (area.frame.minX + offset.x) / scale, y: (area.frame.minY + offset.y) / scale)
        if let writer { return writer.show(area, at: origin, scale: scale) }
        let writer = LayerWriter(model.writtenText)
        writer.onChange = { [weak self] string in
            self?.model.updateText(string)
            // Right away, or each new letter would be cut for a moment.
            self?.updateWriter()
        }
        writer.onFinish = { [weak self] in self?.finishWriting() }
        self.writer = writer
        addSubview(writer)
        writer.show(area, at: origin, scale: scale)
        writer.takeKeyboard()
    }

    private func finishWriting() {
        model.endText()
        // Changing the tool would drop the selection, and what was just written is what people adjust next.
        if model.tool != .select { model.tool = .select }
    }
}
