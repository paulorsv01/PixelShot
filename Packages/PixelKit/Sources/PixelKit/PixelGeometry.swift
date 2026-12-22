import CoreGraphics

/// A pixel in an image, counted from the top-left corner.
public struct PixelPoint: Hashable, Codable, Sendable {
    public var x: Int
    public var y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

/// A half-open pixel rectangle: `maxX` and `maxY` are the first pixels outside it.
public struct PixelRect: Hashable, Codable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Expects whole numbers. Use `integral` first when they may not be.
    public init(_ rect: CGRect) {
        self.init(x: Int(rect.minX), y: Int(rect.minY), width: Int(rect.width), height: Int(rect.height))
    }

    public init(minX: Int, minY: Int, maxX: Int, maxY: Int) {
        self.init(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The rectangle dragged between two pixels, in any direction.
    public init(from start: PixelPoint, to end: PixelPoint) {
        self.init(
            minX: min(start.x, end.x), minY: min(start.y, end.y),
            maxX: max(start.x, end.x), maxY: max(start.y, end.y)
        )
    }

    public var maxX: Int { x + width }
    public var maxY: Int { y + height }
    public var isEmpty: Bool { width <= 0 || height <= 0 }
    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    public func contains(_ point: PixelPoint) -> Bool {
        point.x >= x && point.x < maxX && point.y >= y && point.y < maxY
    }

    public func intersection(_ other: PixelRect) -> PixelRect? {
        let rect = PixelRect(
            minX: max(x, other.x), minY: max(y, other.y),
            maxX: min(maxX, other.maxX), maxY: min(maxY, other.maxY)
        )
        return rect.isEmpty ? nil : rect
    }

    public func offset(dx: Int, dy: Int) -> PixelRect {
        PixelRect(x: x + dx, y: y + dy, width: width, height: height)
    }

    /// Moves the rectangle back inside `bounds` without resizing it.
    public func clamped(to bounds: PixelRect) -> PixelRect {
        PixelRect(
            x: max(bounds.x, min(x, bounds.maxX - width)),
            y: max(bounds.y, min(y, bounds.maxY - height)),
            width: width, height: height
        )
    }
}
