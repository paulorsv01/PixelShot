import CoreGraphics

/// The way from one point to another, straight or around something.
struct Bow {
    let from: CGPoint
    let to: CGPoint
    /// How far the middle is from the straight way, to the left of it, for the distance between the ends.
    let bend: CGFloat

    init(from: CGPoint, to: CGPoint, bend: CGFloat = 0) {
        self.from = from
        self.to = to
        self.bend = bend
    }

    /// The bend whose middle is as far from the straight way as `point`. Nil close to it, because nobody can draw a straight line.
    static func bend(from: CGPoint, to: CGPoint, through point: CGPoint, slop: CGFloat) -> CGFloat? {
        let straight = Bow(from: from, to: to)
        guard straight.distance > 0 else { return nil }
        let offset = (point.x - from.x) * straight.side.dx + (point.y - from.y) * straight.side.dy
        return abs(offset) < slop ? nil : max(-1, min(1, offset / straight.distance))
    }

    var middle: CGPoint { point(at: 0.5) }
    var length: CGFloat { bend == 0 ? distance : zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
    /// Where someone who leaves an end is looking.
    var ahead: CGPoint { moved(straightPoint(at: 0.5), by: 2) }
    var points: [CGPoint] { points(upTo: 1) }

    func points(upTo end: CGFloat) -> [CGPoint] {
        guard bend != 0 else { return [from, point(at: end)] }
        return (0 ... 32).map { point(at: CGFloat($0) / 32 * end) }
    }

    func point(at progress: CGFloat) -> CGPoint { bowed(straightPoint(at: progress), at: progress) }

    /// Takes a point of the straight way along with the bend.
    func bowed(_ point: CGPoint, at progress: CGFloat) -> CGPoint { moved(point, by: 4 * progress * (1 - progress)) }

    private var distance: CGFloat { hypot(to.x - from.x, to.y - from.y) }
    private var side: CGVector {
        distance > 0 ? CGVector(dx: (to.y - from.y) / distance, dy: -(to.x - from.x) / distance) : .zero
    }

    private func straightPoint(at progress: CGFloat) -> CGPoint {
        CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
    }

    private func moved(_ point: CGPoint, by share: CGFloat) -> CGPoint {
        let offset = bend * distance * share
        return CGPoint(x: point.x + side.dx * offset, y: point.y + side.dy * offset)
    }
}

extension Layer {
    /// The way of an arrow or a line.
    var bow: Bow? { ends.map { Bow(from: $0.from, to: $0.to, bend: bend ?? 0) } }
}
