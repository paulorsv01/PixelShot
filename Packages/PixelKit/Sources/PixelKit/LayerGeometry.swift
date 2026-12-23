import CoreGraphics

public extension Layer {
    var isMeasurement: Bool {
        switch content {
        case .distance, .bounds, .guide: true
        default: false
        }
    }

    /// Whether people can write a note next to it. A text is one already and a measurement has its number.
    var takesNote: Bool {
        if case .text = content { return false }
        return !isMeasurement && !isPicture
    }

    /// Where the layer sits, without its line width or label.
    func frame(renderer: ShotRenderer, canvas: CGRect) -> CGRect {
        switch content {
        case .arrow, .line:
            (bow?.points ?? []).frame
        case let .distance(from, to):
            CGRect(from: from, to: to)
        case let .rectangle(rect), let .ellipse(rect), let .highlight(rect), let .redaction(rect), let .spotlight(rect):
            rect.standardized
        case let .loupe(loupe):
            loupe.frame
        case let .picture(picture):
            picture.frame
        case let .text(string, origin):
            renderer.textFrame(string, origin: origin, style: style, width: width)
        case let .counter(center, _):
            CGRect(origin: center, size: .zero).insetBy(
                dx: -renderer.counterRadius(for: style), dy: -renderer.counterRadius(for: style)
            )
        case let .freehand(points):
            points.frame
        case let .bounds(rect):
            rect.cgRect
        case let .guide(axis, position):
            axis == .horizontal
                ? CGRect(x: canvas.minX, y: CGFloat(position), width: canvas.width, height: 0)
                : CGRect(x: CGFloat(position), y: canvas.minY, width: 0, height: canvas.height)
        }
    }

    /// Whether a click at `point` picks this layer. Outlines count only near the line itself.
    func contains(_ point: CGPoint, slop: CGFloat, renderer: ShotRenderer, canvas: CGRect) -> Bool {
        let reach = slop + style.lineWidth * renderer.scale / 2
        func isNear(_ path: CGPath) -> Bool {
            path.copy(strokingWithWidth: reach * 2, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
        }
        switch content {
        case .arrow, .line:
            let path = CGMutablePath()
            path.addLines(between: bow?.points ?? [])
            return isNear(path)
        case let .distance(from, to):
            let path = CGMutablePath()
            path.addLines(between: [from, to])
            return isNear(path)
        case let .freehand(points):
            return isNear(ShotRenderer.smoothPath(points))
        case let .rectangle(rect) where !style.isFilled:
            return isNear(CGPath(rect: rect.standardized, transform: nil))
        case let .ellipse(rect):
            let path = CGPath(ellipseIn: rect.standardized, transform: nil)
            return isNear(path) || (style.isFilled && path.contains(point))
        case let .spotlight(rect):
            return isNear(CGPath(rect: rect.standardized, transform: nil))
        case let .loupe(loupe):
            return loupe.frame.contains(point) || isNear(CGPath(rect: loupe.source, transform: nil))
        case .rectangle, .highlight, .redaction, .text, .counter, .bounds, .guide, .picture:
            return frame(renderer: renderer, canvas: canvas).insetBy(dx: -slop, dy: -slop).contains(point)
        }
    }

    func translated(by delta: CGVector) -> Layer {
        func move(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + delta.dx, y: point.y + delta.dy) }
        func move(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: delta.dx, dy: delta.dy) }
        let columns = Int(delta.dx.rounded())
        let rows = Int(delta.dy.rounded())
        var layer = self
        layer.content = switch content {
        case let .arrow(from, to): .arrow(from: move(from), to: move(to))
        case let .line(from, to): .line(from: move(from), to: move(to))
        case let .distance(from, to): .distance(from: move(from), to: move(to))
        case let .rectangle(rect): .rectangle(move(rect))
        case let .ellipse(rect): .ellipse(move(rect))
        case let .highlight(rect): .highlight(move(rect))
        case let .redaction(rect): .redaction(move(rect))
        case let .spotlight(rect): .spotlight(move(rect))
        case let .loupe(loupe): .loupe(Loupe(move(loupe.source), center: move(loupe.center), zoom: loupe.zoom))
        case var .picture(picture):
            {
                picture.frame = move(picture.frame)
                return .picture(picture)
            }()
        case let .text(string, origin): .text(string, origin: move(origin))
        case let .counter(center, number): .counter(center: move(center), number: number)
        case let .freehand(points): .freehand(points.map(move))
        case let .bounds(rect): .bounds(rect.offset(dx: columns, dy: rows))
        case let .guide(axis, position): .guide(axis, position: position + (axis == .horizontal ? rows : columns))
        }
        return layer
    }

    /// Points the user can drag to reshape the layer. The one of a text sets where its lines break, and the last one of an arrow
    /// how it curves.
    func handles(renderer: ShotRenderer) -> [CGPoint] {
        switch content {
        case let .arrow(from, to), let .line(from, to): [from, to] + (bow.map { [$0.middle] } ?? [])
        case let .distance(from, to): [from, to]
        case let .rectangle(rect), let .ellipse(rect), let .highlight(rect), let .redaction(rect), let .spotlight(rect):
            rect.corners
        case let .loupe(loupe): loupe.frame.corners
        case let .picture(picture): picture.frame.corners
        case let .bounds(rect): rect.cgRect.corners
        case let .text(string, origin):
            [renderer.textFrame(string, origin: origin, style: style, width: width)].map { CGPoint(x: $0.maxX, y: $0.midY) }
        case .counter, .freehand, .guide: []
        }
    }

    func movingHandle(_ index: Int, to point: CGPoint, renderer: ShotRenderer) -> Layer {
        var layer = self
        func resized(_ rect: CGRect) -> CGRect { CGRect(from: rect.corners[(index + 2) % 4], to: point) }
        switch content {
        case let .arrow(from, to) where index == 2, let .line(from, to) where index == 2:
            layer.bend = Bow.bend(from: from, to: to, through: point, slop: 5 * renderer.scale)
        case let .arrow(from, to): layer.content = index == 0 ? .arrow(from: point, to: to) : .arrow(from: from, to: point)
        case let .line(from, to): layer.content = index == 0 ? .line(from: point, to: to) : .line(from: from, to: point)
        case let .distance(from, to):
            // A distance stays on its axis, otherwise its label would not match its length.
            let isHorizontal = abs(to.x - from.x) >= abs(to.y - from.y)
            let fixed = index == 0 ? to : from
            let moved = isHorizontal ? CGPoint(x: point.x.rounded(), y: fixed.y) : CGPoint(x: fixed.x, y: point.y.rounded())
            layer.content = index == 0 ? .distance(from: moved, to: to) : .distance(from: from, to: moved)
        case let .rectangle(rect): layer.content = .rectangle(resized(rect))
        case let .ellipse(rect): layer.content = .ellipse(resized(rect))
        case let .highlight(rect): layer.content = .highlight(resized(rect))
        case let .redaction(rect): layer.content = .redaction(resized(rect))
        case let .spotlight(rect): layer.content = .spotlight(resized(rect))
        case let .loupe(loupe): layer.content = .loupe(loupe.pulled(to: point))
        case let .picture(picture): layer.content = .picture(picture.pulled(corner: index, to: point))
        case let .bounds(rect):
            layer.content = .bounds(PixelRect(resized(rect.cgRect).integral))
        case let .text(_, origin):
            layer.width = max(renderer.textSize(for: style) * 3, point.x - origin.x)
        case .counter, .freehand, .guide: break
        }
        return layer
    }
}

public extension Layer.Content {
    /// The gap around a point, by default in its shorter direction.
    static func distance(across span: EdgeSpan, along axis: EdgeDetector.Axis? = nil) -> Self {
        let rect = span.rect
        return (axis ?? span.shorterAxis) == .horizontal
            ? .distance(from: CGPoint(x: rect.x, y: span.origin.y), to: CGPoint(x: rect.maxX, y: span.origin.y))
            : .distance(from: CGPoint(x: span.origin.x, y: rect.y), to: CGPoint(x: span.origin.x, y: rect.maxY))
    }
}

public extension [Layer] {
    /// The layers that touch `area`, in that area's own coordinates.
    func cropped(to area: PixelRect, renderer: ShotRenderer, canvas: CGRect) -> [Layer] {
        filter { layer in
            // Zero-size frames, such as a straight line, never intersect, so they get a pixel of room.
            layer.frame(renderer: renderer, canvas: canvas).insetBy(dx: -0.5, dy: -0.5).intersects(area.cgRect)
        }
        .map { $0.translated(by: CGVector(dx: -area.x, dy: -area.y)) }
    }
}

public extension CGRect {
    init(from start: CGPoint, to end: CGPoint) {
        self.init(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(end.x - start.x), height: abs(end.y - start.y)
        )
    }

    /// Clockwise from the top-left corner, so the opposite corner is two steps away.
    var corners: [CGPoint] {
        [
            CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: minY),
            CGPoint(x: maxX, y: maxY), CGPoint(x: minX, y: maxY),
        ]
    }
}

extension [CGPoint] {
    /// Around all of them.
    var frame: CGRect {
        dropFirst().reduce(CGRect(origin: first ?? .zero, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }
}
