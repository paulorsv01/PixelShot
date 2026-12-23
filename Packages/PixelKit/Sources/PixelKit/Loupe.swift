import CoreGraphics

/// A part of the picture, larger and possibly somewhere else.
public struct Loupe: Codable, Hashable, Sendable {
    public static let zooms: ClosedRange<CGFloat> = 1.25 ... 8

    /// What it shows.
    public var source: CGRect
    public var center: CGPoint
    /// One while it is being drawn, to see what goes into it.
    public var zoom: CGFloat

    public init(_ source: CGRect, center: CGPoint? = nil, zoom: CGFloat = 1) {
        self.source = source.standardized
        self.center = center ?? CGPoint(x: source.midX, y: source.midY)
        self.zoom = zoom
    }

    public var frame: CGRect {
        CGRect(origin: center, size: .zero).insetBy(dx: -source.width * zoom / 2, dy: -source.height * zoom / 2)
    }

    /// Twice as large, or as large as there is room for, over what it shows.
    public func opened(in canvas: CGRect) -> Loupe {
        let room = min(canvas.width / max(source.width, 1), canvas.height / max(source.height, 1))
        return zoomed(min(2, room)).placed(at: center, in: canvas)
    }

    func placed(at center: CGPoint, in canvas: CGRect) -> Loupe {
        var loupe = self
        loupe.center = center
        let frame = loupe.frame.kept(inside: canvas)
        loupe.center = CGPoint(x: frame.midX, y: frame.midY)
        return loupe
    }

    /// A corner goes to where the pointer is, as far as the shape allows.
    func pulled(to point: CGPoint) -> Loupe {
        zoomed(max(abs(point.x - center.x) * 2 / max(source.width, 1), abs(point.y - center.y) * 2 / max(source.height, 1)))
    }

    private func zoomed(_ zoom: CGFloat) -> Loupe {
        var loupe = self
        loupe.zoom = min(max(zoom, Self.zooms.lowerBound), Self.zooms.upperBound)
        return loupe
    }
}

public extension Layer {
    /// Moved by hand from `point`. A loupe leaves what it shows where it is, or the other way around when that is what is held.
    func pulled(by delta: CGVector, from point: CGPoint) -> Layer {
        guard case var .loupe(loupe) = content else { return translated(by: delta) }
        if loupe.source.contains(point), !loupe.frame.contains(point) {
            loupe.source = loupe.source.offsetBy(dx: delta.dx, dy: delta.dy)
        } else {
            loupe.center = CGPoint(x: loupe.center.x + delta.dx, y: loupe.center.y + delta.dy)
        }
        var layer = self
        layer.content = .loupe(loupe)
        return layer
    }
}
