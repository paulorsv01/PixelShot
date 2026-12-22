/// The free space around a point, up to the first colour change in each direction.
public struct EdgeSpan: Hashable, Sendable {
    public let origin: PixelPoint
    public let rect: PixelRect

    public init(origin: PixelPoint, rect: PixelRect) {
        self.origin = origin
        self.rect = rect
    }

    /// The direction being pointed at, since the longer one is usually the page.
    public var shorterAxis: EdgeDetector.Axis { rect.width <= rect.height ? .horizontal : .vertical }
}

/// Finds where things begin and end in a frozen screen by looking for colour changes.
public struct EdgeDetector: Sendable {
    public static let toleranceRange = 2 ... 80
    /// Low enough for a white card on a light gray page, high enough to look past most soft shadows.
    public static let defaultTolerance = 8

    public let buffer: PixelBuffer
    public var tolerance: Int

    public init(buffer: PixelBuffer, tolerance: Int = defaultTolerance) {
        self.buffer = buffer
        self.tolerance = tolerance
    }

    public func span(at point: PixelPoint) -> EdgeSpan? {
        guard buffer.bounds.contains(point) else { return nil }
        let reference = buffer.offset(point.x, point.y)
        func reach(_ dx: Int, _ dy: Int) -> Int {
            var distance = 0
            var x = point.x + dx
            var y = point.y + dy
            while x >= 0, y >= 0, x < buffer.width, y < buffer.height,
                  buffer.difference(reference, buffer.offset(x, y)) <= tolerance {
                distance += 1
                x += dx
                y += dy
            }
            return distance
        }
        let rect = PixelRect(
            minX: point.x - reach(-1, 0), minY: point.y - reach(0, -1),
            maxX: point.x + reach(1, 0) + 1, maxY: point.y + reach(0, 1) + 1
        )
        return EdgeSpan(origin: point, rect: rect)
    }

    /// Shrinks a loose selection to the object inside it. Returns nil when nothing stands out.
    public func object(in selection: PixelRect) -> PixelRect? {
        guard let area = selection.intersection(buffer.bounds) else { return nil }
        let background = buffer.offset(area.x, area.y)
        func stands(_ x: Int, _ y: Int) -> Bool {
            buffer.difference(background, buffer.offset(x, y)) > tolerance
        }
        var minY = area.y
        var maxY = area.maxY
        var minX = area.x
        var maxX = area.maxX
        func rowIsEmpty(_ y: Int) -> Bool { !(minX ..< maxX).contains { stands($0, y) } }
        func columnIsEmpty(_ x: Int) -> Bool { !(minY ..< maxY).contains { stands(x, $0) } }
        while minY < maxY, rowIsEmpty(minY) { minY += 1 }
        guard minY < maxY else { return nil }
        while rowIsEmpty(maxY - 1) { maxY -= 1 }
        while columnIsEmpty(minX) { minX += 1 }
        while columnIsEmpty(maxX - 1) { maxX -= 1 }
        return PixelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    public enum Axis: String, CaseIterable, Hashable, Codable, Sendable {
        case horizontal, vertical

        public var other: Axis { self == .horizontal ? .vertical : .horizontal }
    }

    /// The closest edge to a guide dropped at `point`, or the point itself when none is near.
    public func guidePosition(_ axis: Axis, near point: PixelPoint, within reach: Int = 6) -> Int {
        let position = axis == .horizontal ? point.y : point.x
        let limit = axis == .horizontal ? buffer.height : buffer.width
        func isEdge(_ candidate: Int) -> Bool {
            guard candidate > 0, candidate < limit else { return false }
            let (before, after) = axis == .horizontal
                ? (buffer.offset(point.x, candidate - 1), buffer.offset(point.x, candidate))
                : (buffer.offset(candidate - 1, point.y), buffer.offset(candidate, point.y))
            return buffer.difference(before, after) > tolerance
        }
        guard buffer.bounds.contains(point) else { return max(0, min(position, limit)) }
        for distance in 0 ... reach {
            if isEdge(position - distance) { return position - distance }
            if isEdge(position + distance) { return position + distance }
        }
        return position
    }
}
