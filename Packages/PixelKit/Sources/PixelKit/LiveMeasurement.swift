import CoreGraphics

/// What is measured under the pointer before anything is kept.
public struct LiveMeasurement: Hashable, Sendable {
    /// What a click or the end of the drag leaves behind.
    let kept: Layer.Content?
    /// The other direction of the same gap.
    let other: Layer.Content?
    let label: String
    let pointer: PixelPoint

    /// The gap around a point, in both directions.
    public init(_ span: EdgeSpan, keeping axis: EdgeDetector.Axis, ruler: Ruler) {
        kept = .distance(across: span, along: axis)
        other = .distance(across: span, along: axis.other)
        label = ruler.label(width: span.rect.width, height: span.rect.height)
        pointer = span.origin
    }

    /// What is being dragged. Without `isKept`, only its size is shown.
    public init(_ rect: PixelRect, at pointer: PixelPoint, ruler: Ruler, isKept: Bool = true) {
        kept = isKept ? .bounds(rect) : nil
        other = nil
        label = ruler.label(width: rect.width, height: rect.height)
        self.pointer = pointer
    }
}

public extension ShotRenderer {
    /// `sample` is the colour under the pointer and what to say about it.
    func draw(
        _ live: LiveMeasurement, sample: (color: PixelColor, text: String)? = nil, accent: Accent, canvas: CGRect,
        over background: PixelBuffer?, in context: CGContext
    ) {
        for (content, opacity) in [(live.other, 0.45), (live.kept, 1)] {
            guard let content else { continue }
            context.saveGState()
            context.setAlpha(opacity)
            drawMeasurement(content, accent: accent, canvas: canvas, over: background, in: context)
            context.restoreGState()
        }
        drawLabel(live.label, sample: sample, near: CGPoint(x: live.pointer.x, y: live.pointer.y), canvas: canvas, in: context)
    }

    /// Everything that `draw(_:sample:)` covers, for drawing only that part again.
    func area(of live: LiveMeasurement, sample: String? = nil, canvas: CGRect) -> CGRect {
        let label = labelFrame(live.label, sample: sample, near: CGPoint(x: live.pointer.x, y: live.pointer.y), canvas: canvas)
        return [live.kept, live.other].compactMap(\.self).flatMap { lines(of: $0, canvas: canvas) }.reduce(label) { $0.union($1) }
    }
}
