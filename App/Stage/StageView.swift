import AppKit
import Carbon.HIToolbox
import PixelKit
import SwiftUI

/// Shows one frozen display and turns events into calls on the model.
final class StageView: NSView {
    private let display: FrozenDisplay
    private let model: StageModel
    /// Above, under and at the sides of what is highlighted. A shape as large as the display with a hole in it would be drawn
    /// again for every movement of the pointer.
    private let shades = (0 ..< 4).map { _ in CALayer() }
    private let border = CALayer()
    private let reference = CALayer()
    private let overlay: StageOverlayView
    private let bar: StageBarHost
    private(set) var cursor = NSCursor.crosshair
    /// What is over the frozen screen where the pointer is.
    private weak var hovered: NSView? {
        didSet { if hovered !== oldValue { updateCursor() } }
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
        shades.forEach { $0.backgroundColor = NSColor.black.withAlphaComponent(0.3).cgColor }
        border.borderWidth = 1
        reference.contentsGravity = .resize
        reference.magnificationFilter = .nearest
        for sublayer in [picture, reference] + shades + [border] { layer?.addSublayer(sublayer) }

        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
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
            overlay.update()
            updateCursor()
            // The keyboard comes back from the text fields that ask for a scale or a size.
            let isTyping = model.isSettingScale || model.isShowingOptions && model.shape.size != nil
            if !isTyping, window?.firstResponder !== self { window?.makeFirstResponder(self) }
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
        let hole = highlight?.intersection(bounds) ?? .zero
        let sides = [
            CGRect(x: 0, y: 0, width: bounds.width, height: hole.minY),
            CGRect(x: 0, y: hole.maxY, width: bounds.width, height: bounds.height - hole.maxY),
            CGRect(x: 0, y: hole.minY, width: hole.minX, height: hole.height),
            CGRect(x: hole.maxX, y: hole.minY, width: bounds.width - hole.maxX, height: hole.height),
        ]
        for (shade, side) in zip(shades, sides) {
            shade.isHidden = model.mode == .measure || model.mode == .reference
            shade.frame = side
        }
        // Around the selection and not over it, except where it reaches the end of the display.
        border.isHidden = highlight == nil || model.mode == .measure
        if let highlight { border.frame = highlight.insetBy(dx: -1, dy: -1).intersection(bounds) }
        border.borderColor = Accent.current.cgColor
        bar.isHidden = !isActive || model.isDragging
        updateReference()
    }

    func show(_ camera: CameraBubble) { camera.show(on: self, below: bar) }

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
        if let hovered { return hovered is CameraBubbleView ? .openHand : .arrow }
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
        let hit = superview.flatMap { hitTest($0.convert(event.locationInWindow, from: nil)) }
        hovered = hit === self ? nil : hit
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
        guard let image = NSPasteboard.general.picture?.image else {
            NSSound.beep()
            return true
        }
        model.paste(image)
        return true
    }

    override func flagsChanged(with event: NSEvent) { model.keepsLongerSide = event.modifierFlags.contains(.shift) }

    override func keyUp(with event: NSEvent) {
        if Int(event.keyCode) == kVK_Space { model.holdSpace(false) }
    }
}

/// As large as the display whatever is open. A view that grows with its content moves at once, while the content still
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

    /// Everything there is to draw. The pointer moves far more often than any of it changes.
    private struct Content: Equatable {
        var layers: [Layer] = []
        var ruler = Ruler.pixels
        var accent = Accent.yellow
        /// The shade of a line depends on them, and they arrive after the first drawing.
        var hasPixels = false
        var live: LiveMeasurement?
        var sample: Sample?
        var size: Size?
        var handles: [CGPoint] = []
    }

    private struct Sample: Equatable {
        let color: PixelColor
        let text: String
    }

    private struct Size: Equatable {
        let text: String
        let rect: CGRect
    }

    private var content = Content()

    /// Reads everything again and redraws only where something is different.
    func update() {
        let (layers, live) = shown
        let new = Content(
            layers: layers, ruler: model.ruler, accent: .current, hasPixels: model.buffers[display.id] != nil, live: live,
            sample: live == nil ? nil : sample, size: size, handles: handles
        )
        let old = content
        guard new != old else { return }
        content = new
        guard new.layers == old.layers, new.ruler == old.ruler, new.accent == old.accent, new.hasPixels == old.hasPixels else {
            needsDisplay = true
            return
        }
        for area in changingAreas(old) + changingAreas(new) { setNeedsDisplay(area) }
    }

    /// Where everything but the layers is, in points.
    private func changingAreas(_ content: Content) -> [CGRect] {
        let renderer = ShotRenderer(scale: display.scale), canvas = display.bounds.cgRect
        var areas = content.handles.map { CGRect(origin: $0, size: .zero).insetBy(dx: -handleRadius, dy: -handleRadius) }
        if let live = content.live { areas.append(renderer.area(of: live, sample: content.sample?.text, canvas: canvas)) }
        if let size = content.size { areas.append(renderer.labelFrame(size.text, above: size.rect, canvas: canvas)) }
        // Edges are soft and end between two pixels.
        return areas.map { $0.applying(CGAffineTransform(scaleX: 1 / display.scale, y: 1 / display.scale)).insetBy(dx: -2, dy: -2).integral }
    }

    private var handleRadius: CGFloat { 4 * display.scale }

    /// Shown with the gap under the pointer.
    private var sample: Sample? {
        guard model.activeID == display.id, let color = model.hoveredColor else { return nil }
        return Sample(color: color, text: color == model.copiedColor ? String(localized: "Copied") : color.hex)
    }

    /// The size of what is chosen, next to it. While dragging, it follows the pointer instead.
    private var size: Size? {
        guard model.activeID == display.id, ![.measure, .reference, .text].contains(model.mode), model.drag == nil,
              let rect = model.highlight else { return nil }
        return Size(text: Ruler.pixels.label(width: rect.width, height: rect.height), rect: rect.cgRect)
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
    private var shown: (layers: [Layer], live: LiveMeasurement?) {
        let layers = model.layers[display.id] ?? []
        guard model.activeID == display.id else { return (layers, nil) }
        let isMeasuring = model.mode == .measure
        if let rect = model.drag?.rect, let pointer = model.pointer {
            return (layers, LiveMeasurement(rect, at: pointer, ruler: isMeasuring ? model.ruler : .pixels, isKept: isMeasuring))
        }
        return (layers, model.liveSpan.map { LiveMeasurement($0, keeping: model.keptAxis ?? $0.shorterAxis, ruler: model.ruler) })
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let renderer = ShotRenderer(scale: display.scale)
        let canvas = display.bounds.cgRect
        let background = model.buffers[display.id]
        context.scaleBy(x: 1 / display.scale, y: 1 / display.scale)
        renderer.drawLayers(content.layers, ruler: content.ruler, canvas: canvas, over: background, in: context)
        if let live = content.live {
            let sample = content.sample.map { (color: $0.color, text: $0.text) }
            renderer.draw(live, sample: sample, accent: content.accent, canvas: canvas, over: background, in: context)
        }
        if let size = content.size { renderer.drawLabel(size.text, above: size.rect, canvas: canvas, in: context) }
        for handle in content.handles {
            let circle = CGRect(origin: handle, size: .zero).insetBy(dx: -handleRadius, dy: -handleRadius)
            context.setFillColor(content.accent.cgColor)
            context.fillEllipse(in: circle)
            context.setStrokeColor(NSColor(Color.ink).withAlphaComponent(0.6).cgColor)
            context.setLineWidth(display.scale)
            context.strokeEllipse(in: circle)
        }
    }
}
