import AppKit
import Carbon.HIToolbox
import PixelKit
import SwiftUI

/// Shows one frozen display and turns events into calls on the model.
final class StageView: NSView {
    private let display: FrozenDisplay
    private let model: StageModel
    private let dim = CAShapeLayer()
    private let border = CAShapeLayer()
    private let reference = CALayer()
    private let overlay: StageOverlayView
    private let bar: StageBarHost
    private(set) var cursor = NSCursor.crosshair
    private var isOverBar = false {
        didSet { if isOverBar != oldValue { updateCursor() } }
    }

    init(display: FrozenDisplay, model: StageModel, preferences: Preferences) {
        self.display = display
        self.model = model
        overlay = StageOverlayView(display: display, model: model)
        bar = StageBarHost(rootView: StageBar(model: model, preferences: preferences, footprint: .init()))
        super.init(frame: CGRect(origin: .zero, size: display.frame.size))
        wantsLayer = true

        let picture = CALayer()
        picture.contents = display.image
        picture.frame = bounds
        picture.contentsGravity = .resize
        picture.magnificationFilter = .nearest
        dim.fillColor = NSColor.black.withAlphaComponent(0.3).cgColor
        dim.fillRule = .evenOdd
        border.fillColor = nil
        border.lineWidth = 1
        for shape in [dim, border] { shape.frame = bounds }
        reference.contentsGravity = .resize
        reference.magnificationFilter = .nearest
        for sublayer in [picture, reference, dim, border] { layer?.addSublayer(sublayer) }

        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: centerXAnchor, constant: -StageBar.width / 2 - StageBar.margin),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.topAnchor.constraint(equalTo: topAnchor),
            bar.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -28),
        ])
        refresh()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    /// Redraws and subscribes to the next change of anything it read.
    private func refresh() {
        withObservationTracking {
            updateShapes()
            overlay.needsDisplay = true
            overlay.trackChanges()
            updateCursor()
            // The keyboard comes back from the text field that asks for the scale.
            if !model.isSettingScale, window?.firstResponder !== self { window?.makeFirstResponder(self) }
        } onChange: { [weak self] in
            // Fires before the new value is stored, so the redraw has to wait for the next turn.
            Task { @MainActor in self?.refresh() }
        }
    }

    private func updateShapes() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let isActive = model.activeID == display.id
        let highlight = isActive ? model.highlight.map(pointRect) : nil
        dim.isHidden = model.mode == .measure || model.mode == .reference
        let path = CGMutablePath()
        path.addRect(bounds)
        if let highlight { path.addRect(highlight) }
        dim.path = path
        // Around the selection and not over it, except where it reaches the end of the display.
        border.path = highlight.map {
            CGPath(rect: $0.insetBy(dx: -0.5, dy: -0.5).intersection(bounds.insetBy(dx: 0.5, dy: 0.5)), transform: nil)
        }
        border.isHidden = model.mode == .measure
        border.strokeColor = Accent.current.cgColor
        bar.isHidden = !isActive || model.isDragging
        updateReference()
    }

    private func updateReference() {
        guard let shown = model.reference, shown.displayID == display.id else {
            reference.contents = nil
            reference.isHidden = true
            return
        }
        reference.isHidden = false
        reference.contents = shown.image
        reference.frame = pointRect(shown.frame)
        reference.opacity = shown.showsDifference ? 1 : Float(shown.opacity)
        reference.compositingFilter = shown.showsDifference ? "differenceBlendMode" : nil
    }

    private func pointRect(_ rect: PixelRect) -> CGRect {
        rect.cgRect.applying(CGAffineTransform(scaleX: 1 / display.scale, y: 1 / display.scale))
    }

    // MARK: - Events

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }

    /// Called while tracking changes, because leaving the edge of an area may change nothing but the cursor.
    private func updateCursor() {
        let next = currentCursor
        guard next != cursor else { return }
        cursor = next
        window?.invalidateCursorRects(for: self)
    }

    private var currentCursor: NSCursor {
        guard !isOverBar else { return .arrow }
        guard model.mode != .reference else { return .openHand }
        guard model.activeID == display.id, let grip = model.grip else { return .crosshair }
        let position: NSCursor.FrameResizePosition? = switch grip {
        case [.top, .left]: .topLeft
        case [.top, .right]: .topRight
        case [.bottom, .left]: .bottomLeft
        case [.bottom, .right]: .bottomRight
        case .left: .left
        case .right: .right
        case .top: .top
        case .bottom: .bottom
        default: nil
        }
        return position.map { .frameResize(position: $0, directions: .all) } ?? (model.isDragging ? .closedHand : .openHand)
    }

    private func location(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x * display.scale, y: point.y * display.scale)
    }

    override func mouseEntered(with event: NSEvent) {
        window?.makeKey()
        mouseMoved(with: event)
    }

    override func mouseExited(with _: NSEvent) { model.pointerExited(display.id) }
    override func mouseMoved(with event: NSEvent) {
        isOverBar = superview.map { hitTest($0.convert(event.locationInWindow, from: nil)) !== self } ?? false
        model.pointerMoved(to: location(event), on: display.id)
    }

    override func mouseDown(with event: NSEvent) {
        model.pointerDown(at: location(event), on: display.id, modifiers: event.modifierFlags)
    }

    override func mouseDragged(with event: NSEvent) {
        model.pointerDragged(to: location(event), modifiers: event.modifierFlags)
    }

    override func mouseUp(with event: NSEvent) { model.pointerUp(modifiers: event.modifierFlags) }

    // Control-click arrives as a right click, and Control is how a private capture is asked for.
    override func rightMouseDown(with event: NSEvent) { mouseDown(with: event) }
    override func rightMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func rightMouseUp(with event: NSEvent) { mouseUp(with: event) }

    override func keyDown(with event: NSEvent) {
        let step = event.modifierFlags.contains(.shift) ? 10 : 1
        switch Int(event.keyCode) {
        case kVK_Escape: model.press(.escape)
        case kVK_Return, kVK_ANSI_KeypadEnter: model.press(.confirm, modifiers: event.modifierFlags)
        case kVK_Delete, kVK_ForwardDelete: model.press(.delete)
        case kVK_LeftArrow: model.press(.arrow(dx: -step, dy: 0))
        case kVK_RightArrow: model.press(.arrow(dx: step, dy: 0))
        case kVK_UpArrow: model.press(.arrow(dx: 0, dy: -step))
        case kVK_DownArrow: model.press(.arrow(dx: 0, dy: step))
        case kVK_Space: if !event.isARepeat { model.holdSpace(true) }
        default:
            guard event.modifierFlags.isDisjoint(with: [.command, .option]),
                  let character = event.charactersIgnoringModifiers?.lowercased().first else { return }
            model.press(.character(character), modifiers: event.modifierFlags)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "v" else {
            return super.performKeyEquivalent(with: event)
        }
        guard let image = Self.pastedImage() else {
            NSSound.beep()
            return true
        }
        model.paste(image)
        return true
    }

    /// An image on the clipboard, or an image file copied in the Finder.
    private static func pastedImage() -> CGImage? {
        let pasteboard = NSPasteboard.general
        // Files come first because the Finder also copies their icon as an image.
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        if let image = files?.lazy.compactMap({ try? ImageFile.read($0) }).first { return image }
        return [NSPasteboard.PasteboardType.png, .tiff].lazy
            .compactMap { pasteboard.data(forType: $0).flatMap(ImageFile.decode) }.first
    }

    override func flagsChanged(with event: NSEvent) { model.keepsLongerSide = event.modifierFlags.contains(.shift) }

    override func keyUp(with event: NSEvent) {
        if Int(event.keyCode) == kVK_Space { model.holdSpace(false) }
    }
}

/// As tall as the display whatever is open. A view that grows with its content moves at once, while the content still
/// animates from where it was, and the whole bar jumps.
private final class StageBarHost: NSHostingView<StageBar> {
    required init(rootView: StageBar) {
        super.init(rootView: rootView)
        sizingOptions = []
        safeAreaRegions = []
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    /// What the bar leaves free belongs to the screen behind it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        rootView.footprint.contains(convert(point, from: superview)) ? super.hitTest(point) : nil
    }
}

/// Measurements and guides, drawn by the same renderer that exports them.
private final class StageOverlayView: NSView {
    private let display: FrozenDisplay
    private let model: StageModel

    init(display: FrozenDisplay, model: StageModel) {
        self.display = display
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var isFlipped: Bool { true }
    override func hitTest(_: NSPoint) -> NSView? { nil }

    func trackChanges() { _ = (shown, handles, size, model.hoveredColor, model.copiedColor, Accent.current) }

    /// Shown with the gap under the pointer.
    private var sample: (color: PixelColor, text: String)? {
        guard model.activeID == display.id, let color = model.hoveredColor else { return nil }
        return (color, color == model.copiedColor ? String(localized: "Copied") : color.hex)
    }

    /// The size of what is chosen, next to it. While dragging, it follows the pointer instead.
    private var size: (text: String, rect: CGRect)? {
        guard model.activeID == display.id, ![.measure, .reference, .text].contains(model.mode), model.drag == nil,
              let rect = model.highlight else { return nil }
        return (Ruler.pixels.label(width: rect.width, height: rect.height), rect.cgRect)
    }

    /// Where the area of a video can be pulled. Gone while it is, so that they don't hide the edge being placed.
    private var handles: [CGPoint] {
        guard model.activeID == display.id, !model.isDragging, !model.recordsDisplay,
              let rect = model.selection?.cgRect else { return [] }
        return [rect.minX, rect.midX, rect.maxX].flatMap { x in
            [rect.minY, rect.midY, rect.maxY].map { CGPoint(x: x, y: $0) }
        }.filter { $0 != CGPoint(x: rect.midX, y: rect.midY) }
    }

    /// What is held on the screen and, under the pointer, what a click or the end of the drag would keep.
    private var shown: (layers: [Layer], live: [(content: Layer.Content, isKept: Bool)], label: String?, pointer: PixelPoint?) {
        let layers = model.layers[display.id] ?? []
        guard model.activeID == display.id else { return (layers, [], nil, nil) }
        let isMeasuring = model.mode == .measure
        if let rect = model.drag?.rect {
            let ruler = isMeasuring ? model.ruler : .pixels
            return (layers, isMeasuring ? [(.bounds(rect), true)] : [], ruler.label(width: rect.width, height: rect.height), model.pointer)
        }
        guard let span = model.liveSpan else { return (layers, [], nil, nil) }
        let label = model.ruler.label(width: span.rect.width, height: span.rect.height)
        let kept = model.keptAxis ?? span.shorterAxis
        let cross: [(Layer.Content, Bool)] = [(.distance(across: span, along: kept.other), false), (.distance(across: span, along: kept), true)]
        return (layers, cross, label, span.origin)
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let (layers, live, label, pointer) = shown
        let renderer = ShotRenderer(scale: display.scale)
        let canvas = display.bounds.cgRect
        let background = model.buffers[display.id]
        context.scaleBy(x: 1 / display.scale, y: 1 / display.scale)
        renderer.drawLayers(layers, ruler: model.ruler, canvas: canvas, over: background, in: context)
        for (content, isKept) in live {
            context.saveGState()
            // The side that a click leaves behind.
            if !isKept { context.setAlpha(0.45) }
            renderer.drawMeasurement(content, accent: .current, canvas: canvas, over: background, in: context)
            context.restoreGState()
        }
        if let label, let pointer {
            renderer.drawLabel(label, sample: sample, near: CGPoint(x: pointer.x, y: pointer.y), canvas: canvas, in: context)
        }
        if let size { renderer.drawLabel(size.text, above: size.rect, canvas: canvas, in: context) }
        let radius = 4 * display.scale
        for handle in handles {
            let circle = CGRect(x: handle.x - radius, y: handle.y - radius, width: radius * 2, height: radius * 2)
            context.setFillColor(Accent.current.cgColor)
            context.fillEllipse(in: circle)
            context.setStrokeColor(NSColor(Color.ink).withAlphaComponent(0.6).cgColor)
            context.setLineWidth(display.scale)
            context.strokeEllipse(in: circle)
        }
    }
}
