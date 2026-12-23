import AppKit
import Carbon.HIToolbox
import PixelKit
import SwiftUI

/// Both pictures, under a line that uncovers one or the other, or next to each other.
struct ComparisonCanvas: NSViewRepresentable {
    let comparison: Comparison

    func makeNSView(context _: Context) -> PictureScrollView {
        let canvas = ComparisonCanvasView(comparison: comparison)
        let view = PictureScrollView(canvas: canvas, topInset: 36)
        canvas.onResize = { [weak view] in view?.fitIfNeeded() }
        return view
    }

    func updateNSView(_: PictureScrollView, context _: Context) {}
}

final class ComparisonCanvasView: NSView {
    var onResize: (() -> Void)?
    private let comparison: Comparison
    private static let gap: CGFloat = 24
    /// Half of what is drawn over the line, in screen points.
    private static let handleRadius: CGFloat = 16

    init(comparison: Comparison) {
        self.comparison = comparison
        super.init(frame: .zero)
        wantsLayer = true
        refresh()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    private var page: CGSize {
        CGSize(width: comparison.canvas.width / comparison.scale, height: comparison.canvas.height / comparison.scale)
    }

    private var lineX: CGFloat { (page.width * comparison.position * comparison.scale).rounded() / comparison.scale }
    private var unit: CGFloat { 1 / max(enclosingScrollView?.magnification ?? 1, 0.05) }

    private func refresh() {
        withObservationTracking {
            _ = (comparison.position, comparison.marksChanges, comparison.changes, comparison.before.record.id, comparison.after.record.id, Accent.current)
            let isSlider = comparison.layout == .slider
            let size = CGSize(width: isSlider ? page.width : page.width * 2 + Self.gap, height: page.height)
            if frame.size != size {
                setFrameSize(size)
                onResize?()
            }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: - Drawing

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.interpolationQuality = .high
        let whole = CGRect(origin: .zero, size: page)
        switch comparison.layout {
        case .sideBySide:
            draw(.before, in: whole, at: 0, context)
            draw(.after, in: whole, at: page.width + Self.gap, context)
        case .slider:
            let (left, right) = whole.divided(atDistance: lineX, from: .minXEdge)
            draw(.before, in: left, at: 0, context)
            draw(.after, in: right, at: 0, context)
            drawLine(context)
        }
    }

    private func draw(_ side: Comparison.Side, in visible: CGRect, at x: CGFloat, _ context: CGContext) {
        let image = comparison.picture(side).image
        let scale = comparison.scale
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: x, y: 0)
        context.clip(to: visible)
        let frame = CGRect(x: 0, y: 0, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        context.saveGState()
        context.translateBy(x: 0, y: frame.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: frame)
        context.restoreGState()
        guard comparison.marksChanges, let changes = comparison.changes else { return }
        context.scaleBy(x: 1 / scale, y: 1 / scale)
        ComparisonPicture.outline(changes, accent: .current, scale: scale * unit, in: context)
    }

    private func drawLine(_ context: CGContext) {
        // Dark on both sides, because the bright line disappears on a white page.
        context.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        context.fill(CGRect(x: lineX - 1.5 * unit, y: 0, width: 3 * unit, height: page.height))
        context.setFillColor(Accent.current.cgColor)
        context.fill(CGRect(x: lineX - 0.5 * unit, y: 0, width: unit, height: page.height))

        let center = CGPoint(x: lineX, y: visibleMiddle)
        let radius = Self.handleRadius * unit
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 6, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        context.setFillColor(Accent.current.cgColor)
        context.fillEllipse(in: circle)
        context.restoreGState()
        context.setStrokeColor(NSColor(Color.ink).cgColor)
        context.setLineWidth(2 * unit)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for side: CGFloat in [-1, 1] {
            context.move(to: CGPoint(x: center.x + side * 5 * unit, y: center.y - 4.5 * unit))
            context.addLine(to: CGPoint(x: center.x + side * 9.5 * unit, y: center.y))
            context.addLine(to: CGPoint(x: center.x + side * 5 * unit, y: center.y + 4.5 * unit))
        }
        context.strokePath()
    }

    /// The handle stays in sight in a long page.
    private var visibleMiddle: CGFloat {
        let visible = visibleRect.intersection(bounds)
        return visible.isEmpty ? page.height / 2 : visible.midY
    }

    // MARK: - Events

    override func resetCursorRects() {
        guard comparison.layout == .slider else { return }
        addCursorRect(visibleRect, cursor: .columnResize)
    }

    override func mouseDown(with event: NSEvent) { follow(event) }
    override func mouseDragged(with event: NSEvent) { follow(event) }

    private func follow(_ event: NSEvent) {
        window?.makeFirstResponder(self)
        guard comparison.layout == .slider, page.width > 0 else { return }
        comparison.moveLine(to: convert(event.locationInWindow, from: nil).x / page.width)
    }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 0.1 : 0.01
        switch Int(event.keyCode) {
        case kVK_LeftArrow where comparison.layout == .slider: comparison.moveLine(to: comparison.position - step)
        case kVK_RightArrow where comparison.layout == .slider: comparison.moveLine(to: comparison.position + step)
        case kVK_Escape: window?.performClose(nil)
        default: super.keyDown(with: event)
        }
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { comparison.layout == .slider ? .slider : .image }
    override func accessibilityLabel() -> String? { String(localized: "Before and after") }
    override func accessibilityValue() -> Any? { comparison.position }
    override func accessibilityPerformIncrement() -> Bool { nudge(0.1) }
    override func accessibilityPerformDecrement() -> Bool { nudge(-0.1) }

    private func nudge(_ step: CGFloat) -> Bool {
        comparison.moveLine(to: comparison.position + step)
        return true
    }
}
