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

    /// The same, but as wide for its height as `ratio` says. It reaches as far as the pointer went in one direction, and
    /// stops where `bounds` would take a part of it.
    public init(from start: PixelPoint, to end: PixelPoint, ratio: Double, within bounds: PixelRect) {
        let isLeft = end.x < start.x, isAbove = end.y < start.y
        let room = (
            width: Double(isLeft ? start.x - bounds.x : bounds.maxX - start.x),
            height: Double(isAbove ? start.y - bounds.y : bounds.maxY - start.y)
        )
        let wanted = max(Double(abs(end.x - start.x)), Double(abs(end.y - start.y)) * ratio)
        let width = max(0, min(wanted, room.width, room.height * ratio))
        let size = (width: Int(width.rounded()), height: Int((width / ratio).rounded()))
        self.init(
            x: isLeft ? start.x - size.width : start.x, y: isAbove ? start.y - size.height : start.y,
            width: size.width, height: size.height
        )
    }

    /// The largest one of a ratio that fits, as close to `center` as `bounds` allows.
    public init(ratio: Double, within bounds: PixelRect, around center: PixelPoint) {
        let width = min(Double(bounds.width), Double(bounds.height) * ratio)
        let size = (width: Int(width.rounded(.down)), height: Int((width / ratio).rounded(.down)))
        self.init(
            x: min(max(center.x - size.width / 2, bounds.x), bounds.maxX - size.width),
            y: min(max(center.y - size.height / 2, bounds.y), bounds.maxY - size.height), width: size.width, height: size.height
        )
    }

    /// The same size somewhere else, as far as `bounds` allows.
    public func moved(x: Int, y: Int, within bounds: PixelRect) -> PixelRect {
        PixelRect(
            x: min(max(self.x + x, bounds.x), bounds.maxX - width), y: min(max(self.y + y, bounds.y), bounds.maxY - height),
            width: width, height: height
        )
    }

    public var center: PixelPoint { PixelPoint(x: x + width / 2, y: y + height / 2) }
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
