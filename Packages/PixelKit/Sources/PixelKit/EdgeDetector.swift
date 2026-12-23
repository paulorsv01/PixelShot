/// The free space around a point, up to the first edge in each direction.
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
    /// How faint an edge can be and still count.
    public enum Sensitivity: String, CaseIterable, Hashable, Codable, Sendable {
        /// Only what is clearly another thing. Looks past shadows, faint borders and the fringes of text.
        case low
        /// Also a card that is barely lighter than its page. Looks past gradients, soft shadows and noise.
        case medium
        /// Also hairlines that can barely be seen, and the beginning of a shadow.
        case high
    }

    public enum Axis: String, CaseIterable, Hashable, Codable, Sendable {
        case horizontal, vertical

        public var other: Axis { self == .horizontal ? .vertical : .horizontal }
    }

    private enum Rule {
        case sensitivity(Sensitivity)
        /// A fixed difference from the first pixel, for scripts that need exactly that.
        case tolerance(Int)
    }

    public static let toleranceRange = 2 ... 80

    public let buffer: PixelBuffer
    private let rule: Rule

    public init(buffer: PixelBuffer, sensitivity: Sensitivity = .medium) {
        self.buffer = buffer
        rule = .sensitivity(sensitivity)
    }

    public init(buffer: PixelBuffer, tolerance: Int) {
        self.buffer = buffer
        rule = .tolerance(tolerance)
    }

    public func span(at point: PixelPoint) -> EdgeSpan? {
        guard buffer.bounds.contains(point) else { return nil }
        func rect(_ reach: (_ dx: Int, _ dy: Int) -> Int) -> PixelRect {
            PixelRect(
                minX: point.x - reach(-1, 0), minY: point.y - reach(0, -1),
                maxX: point.x + reach(1, 0) + 1, maxY: point.y + reach(0, 1) + 1
            )
        }
        switch rule {
        case let .sensitivity(sensitivity):
            return EdgeSpan(origin: point, rect: EdgeScanner.scan(buffer, sensitivity) { scanner in
                rect { scanner.reach(from: point, dx: $0, dy: $1) }
            })
        case let .tolerance(tolerance):
            let first = buffer.offset(point.x, point.y)
            return EdgeSpan(origin: point, rect: rect { dx, dy in
                var (x, y, distance) = (point.x + dx, point.y + dy, 0)
                while x >= 0, y >= 0, x < buffer.width, y < buffer.height, buffer.difference(first, buffer.offset(x, y)) <= tolerance {
                    (x, y, distance) = (x + dx, y + dy, distance + 1)
                }
                return distance
            })
        }
    }

    /// Shrinks a loose selection to the object inside it. Returns nil when nothing stands out.
    public func object(in selection: PixelRect) -> PixelRect? {
        guard let area = selection.intersection(buffer.bounds) else { return nil }
        switch rule {
        case let .sensitivity(sensitivity): return EdgeScanner.scan(buffer, sensitivity) { $0.object(in: area) }
        case let .tolerance(tolerance): return object(in: area, tolerance: tolerance)
        }
    }

    private func object(in area: PixelRect, tolerance: Int) -> PixelRect? {
        let background = buffer.offset(area.x, area.y)
        func stands(_ x: Int, _ y: Int) -> Bool { buffer.difference(background, buffer.offset(x, y)) > tolerance }
        var (minX, minY, maxX, maxY) = (area.x, area.y, area.maxX, area.maxY)
        func rowIsEmpty(_ y: Int) -> Bool { !(minX ..< maxX).contains { stands($0, y) } }
        func columnIsEmpty(_ x: Int) -> Bool { !(minY ..< maxY).contains { stands(x, $0) } }
        while minY < maxY, rowIsEmpty(minY) { minY += 1 }
        guard minY < maxY else { return nil }
        while rowIsEmpty(maxY - 1) { maxY -= 1 }
        while columnIsEmpty(minX) { minX += 1 }
        while columnIsEmpty(maxX - 1) { maxX -= 1 }
        return PixelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    /// The closest edge to a guide dropped at `point`, or the point itself when none is near.
    public func guidePosition(_ axis: Axis, near point: PixelPoint, within reach: Int = 6) -> Int {
        let position = axis == .horizontal ? point.y : point.x
        let limit = axis == .horizontal ? buffer.height : buffer.width
        guard buffer.bounds.contains(point) else { return max(0, min(position, limit)) }
        let (dx, dy) = axis == .horizontal ? (0, 1) : (1, 0)
        func isEdge(_ candidate: Int) -> Bool {
            guard candidate > 0, candidate < limit else { return false }
            let (x, y) = axis == .horizontal ? (point.x, candidate) : (candidate, point.y)
            return switch rule {
            case let .sensitivity(sensitivity): EdgeScanner.scan(buffer, sensitivity) { $0.isStep(x: x, y: y, dx: dx, dy: dy) }
            case let .tolerance(tolerance): buffer.difference(buffer.offset(x - dx, y - dy), buffer.offset(x, y)) > tolerance
            }
        }
        for distance in 0 ... reach {
            if isEdge(position - distance) { return position - distance }
            if isEdge(position + distance) { return position + distance }
        }
        return position
    }
}
