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

final class EditorCanvasView: NSView, NSTextFieldDelegate {
    var onResize: (() -> Void)?
    private let session: EditorSession
    private var model: EditorModel { session.model }
    private var scale: CGFloat { model.renderer.scale }
    private var textField: NSTextField?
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
            _ = (model.document, model.selectedID, model.editingID, model.tool, session.wallpaper)
            let frame = CGSize(width: size.width / scale, height: size.height / scale)
            if self.frame.size != frame {
                setFrameSize(frame)
                onResize?()
            }
            updateTextField()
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
        let layers = model.document.layers.filter { $0.id != model.editingID }
        let background = layers.contains(where: \.isMeasurement) ? model.pixels : nil
        model.renderer.drawLayers(layers, ruler: model.document.ruler, canvas: model.canvas, over: background, in: context)
        context.restoreGState()

        context.translateBy(x: offset.x, y: offset.y)
        if isCropping { drawCrop(context) }
        if let selected = model.selected { drawSelection(selected, context) }
        context.restoreGState()
    }

    /// One screen point, whatever the zoom.
    private var hairline: CGFloat { scale / max(enclosingScrollView?.magnification ?? 1, 0.05) }

    private func drawSelection(_ layer: Layer, _ context: CGContext) {
        let unit = hairline
        let frame = layer.frame(renderer: model.renderer, canvas: model.canvas)
        if layer.handles.isEmpty {
            context.setStrokeColor(LayerColor.yellow.cgColor)
            context.setLineWidth(1.5 * unit)
            context.stroke(frame.insetBy(dx: -4 * unit, dy: -4 * unit))
        }
        for handle in layer.handles {
            let circle = CGRect(x: handle.x - 5 * unit, y: handle.y - 5 * unit, width: 10 * unit, height: 10 * unit)
            context.setFillColor(LayerColor.yellow.cgColor)
            context.fillEllipse(in: circle)
            context.setStrokeColor(LayerColor.black.cgColor)
            context.setLineWidth(1.5 * unit)
            context.strokeEllipse(in: circle)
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
        window?.makeFirstResponder(self)
        let point = location(event)
        if event.clickCount == 2, let id = model.selectedID {
            model.editText(id)
            if model.editingID != nil { return }
        }
        model.begin(at: point)
    }

    override func mouseDragged(with event: NSEvent) {
        model.drag(to: location(event), constrained: event.modifierFlags.contains(.shift))
        autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) { model.end(constrained: event.modifierFlags.contains(.shift)) }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: model.tool == .select ? .arrow : model.tool == .text ? .iBeam : .crosshair)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let step = event.modifierFlags.contains(.shift) ? 10 : 1
        switch Int(event.keyCode) {
        case kVK_Delete, kVK_ForwardDelete: model.deleteSelected()
        case kVK_Escape: model.selectedID == nil ? (model.tool = .select) : model.clearSelection()
        case kVK_LeftArrow: model.nudgeSelected(dx: -step, dy: 0)
        case kVK_RightArrow: model.nudgeSelected(dx: step, dy: 0)
        case kVK_UpArrow: model.nudgeSelected(dx: 0, dy: -step)
        case kVK_DownArrow: model.nudgeSelected(dx: 0, dy: step)
        case kVK_Return where isCropping: model.tool = .select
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

    private func updateTextField() {
        guard let layer = model.editing, case let .text(string, origin) = layer.content else {
            if let textField {
                self.textField = nil
                textField.removeFromSuperview()
                window?.makeFirstResponder(self)
            }
            return
        }
        let field = textField ?? makeTextField(string)
        let size = model.renderer.textSize(for: layer.style) / scale
        field.font = .systemFont(ofSize: size, weight: .bold)
        field.textColor = NSColor(cgColor: layer.style.color.cgColor)
        let position = CGPoint(x: (origin.x + offset.x) / scale, y: (origin.y + offset.y) / scale)
        let width = max(field.intrinsicContentSize.width + size, size * 4)
        // The cell draws its text two points in from the edge of the field.
        field.frame = CGRect(x: position.x - 2, y: position.y, width: width, height: field.intrinsicContentSize.height)
        if textField == nil {
            textField = field
            addSubview(field)
            window?.makeFirstResponder(field)
        }
    }

    private func makeTextField(_ string: String) -> NSTextField {
        let field = NSTextField(string: string)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel(String(localized: "Text on the screenshot"))
        return field
    }

    func controlTextDidChange(_: Notification) {
        guard let textField else { return }
        model.updateText(textField.stringValue)
    }

    func controlTextDidEndEditing(_: Notification) {
        guard textField != nil else { return }
        model.endText()
        model.tool = .select
    }

    func control(_: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation) else { return false }
        window?.makeFirstResponder(self)
        return true
    }
}
