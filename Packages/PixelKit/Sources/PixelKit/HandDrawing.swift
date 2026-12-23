import CoreGraphics
import Foundation

/// Lines the way a hand draws them. What a layer looks like depends on its id, so it never changes while it is
/// moved, saved or opened again.
struct HandDrawing {
    private let phases: [CGFloat]
    private let width: CGFloat

    init(id: UUID, width: CGFloat) {
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        phases = bytes.map { CGFloat($0) / 255 }
        self.width = width
    }

    /// A line that leaves its course a little and still ends where it should.
    func line(from: CGPoint, to: CGPoint, bend: CGFloat = 0, index: Int = 0) -> [CGPoint] {
        let bow = Bow(from: from, to: to, bend: bend)
        let length = hypot(to.x - from.x, to.y - from.y)
        guard length > 0 else { return [from, to] }
        let sway = min(length * 0.02, width * 1.1)
        let normal = CGVector(dx: -(to.y - from.y) / length, dy: (to.x - from.x) / length)
        let steps = 24
        return (0 ... steps).map { step in
            let progress = CGFloat(step) / CGFloat(steps)
            let offset = sway * sin(.pi * progress) * wave(progress, index: index)
            return bow.bowed(CGPoint(
                x: from.x + (to.x - from.x) * progress + normal.dx * offset,
                y: from.y + (to.y - from.y) * progress + normal.dy * offset
            ), at: progress)
        }
    }

    /// Four strokes that run a little past the corners.
    func outline(of rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let overshoot = min(width * 0.8, min(rect.width, rect.height) / 8)
        for (index, side) in sides(of: rect).enumerated() {
            let length = max(1, hypot(side.to.x - side.from.x, side.to.y - side.from.y))
            let past = CGVector(dx: (side.to.x - side.from.x) / length, dy: (side.to.y - side.from.y) / length)
            let before = overshoot * phase(index)
            let after = overshoot * phase(index + 4)
            path.addLines(between: line(
                from: CGPoint(x: side.from.x - past.dx * before, y: side.from.y - past.dy * before),
                to: CGPoint(x: side.to.x + past.dx * after, y: side.to.y + past.dy * after), index: index
            ))
        }
        return path
    }

    func area(of rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: sides(of: rect).enumerated().flatMap { line(from: $1.from, to: $1.to, index: $0) })
        path.closeSubpath()
        return path
    }

    /// One turn that closes a bit past its beginning, and not exactly on it.
    func outline(ofEllipseIn rect: CGRect) -> CGPath {
        ellipse(in: rect, turns: 1.06, drift: min(0.05, width * 1.4 / max(1, min(rect.width, rect.height))))
    }

    func area(ofEllipseIn rect: CGRect) -> CGPath { ellipse(in: rect, turns: 1, drift: 0) }

    /// What a pencil leaves: a steady line, thinner where it touches the paper and where it leaves it.
    static func pencil(through points: [CGPoint], width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let points = steadied(points, width: width)
        guard let first = points.first else { return path }
        let step = max(1, width / 2)
        let taper = width * 5
        func radius(_ index: Int) -> CGFloat {
            let distance = CGFloat(min(index, points.count - 1 - index)) * step
            let progress = min(1, distance / taper)
            return width / 2 * (0.4 + 0.6 * progress * (2 - progress))
        }
        guard points.count > 2 else {
            path.addArc(center: first, radius: width / 2, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            return path
        }
        // Pieces that turn the same way, so filling them together leaves neither holes nor seams.
        for index in points.indices {
            let point = points[index]
            path.move(to: CGPoint(x: point.x + radius(index), y: point.y))
            path.addArc(center: point, radius: radius(index), startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            path.closeSubpath()
            guard index + 1 < points.count else { break }
            let next = points[index + 1]
            let length = hypot(next.x - point.x, next.y - point.y)
            guard length > 0 else { continue }
            let normal = CGVector(dx: -(next.y - point.y) / length, dy: (next.x - point.x) / length)
            func side(_ center: CGPoint, _ reach: CGFloat) -> CGPoint {
                CGPoint(x: center.x + normal.dx * reach, y: center.y + normal.dy * reach)
            }
            path.addLines(between: [
                side(point, radius(index)), side(point, -radius(index)),
                side(next, -radius(index + 1)), side(next, radius(index + 1)),
            ])
            path.closeSubpath()
        }
        return path
    }

    // MARK: - Private

    /// The same line in even steps, each one averaged with its neighbours. The ends stay where they were.
    private static func steadied(_ points: [CGPoint], width: CGFloat) -> [CGPoint] {
        guard let first = points.first, let last = points.last else { return [] }
        let step = max(1, width / 2)
        var even = [first]
        var left = step
        for (start, end) in zip(points, points.dropFirst()) {
            let length = hypot(end.x - start.x, end.y - start.y)
            var position = left
            while position <= length, length > 0 {
                even.append(CGPoint(
                    x: start.x + (end.x - start.x) * position / length, y: start.y + (end.y - start.y) * position / length
                ))
                position += step
            }
            left = position - length
        }
        even.append(last)
        for _ in 0 ..< 2 {
            even = even.indices.map { index in
                let reach = min(4, index, even.count - 1 - index)
                let near = even[index - reach ... index + reach]
                let sum = near.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
                return CGPoint(x: sum.x / CGFloat(near.count), y: sum.y / CGFloat(near.count))
            }
        }
        return even
    }

    private func ellipse(in rect: CGRect, turns: CGFloat, drift: CGFloat) -> CGPath {
        let steps = 72
        let start = -.pi / 2 - 0.5 - phase(9) * 0.6
        let sway = min(0.015, width * 0.5 / max(1, min(rect.width, rect.height)))
        let points = (0 ... steps).map { step in
            let progress = CGFloat(step) / CGFloat(steps)
            let angle = start + 2 * .pi * turns * progress
            // Whole waves per turn, so that a filled shape has no notch where it closes.
            let wobble = sway * (sin(angle * 2 + phase(10) * 2 * .pi) + sin(angle * 3 + phase(11) * 2 * .pi))
            let radius = 1 + wobble + drift * (progress - 0.5)
            return CGPoint(
                x: rect.midX + rect.width / 2 * radius * cos(angle), y: rect.midY + rect.height / 2 * radius * sin(angle)
            )
        }
        let path = CGMutablePath()
        path.addLines(between: points)
        if turns == 1 { path.closeSubpath() }
        return path
    }

    private func sides(of rect: CGRect) -> [(from: CGPoint, to: CGPoint)] {
        let corners = rect.corners
        return corners.indices.map { (corners[$0], corners[($0 + 1) % 4]) }
    }

    private func phase(_ index: Int) -> CGFloat { phases[index % phases.count] }

    private func wave(_ progress: CGFloat, index: Int) -> CGFloat {
        0.7 * sin(2 * .pi * (progress * 0.6 + phase(index * 2))) + 0.3 * sin(2 * .pi * (progress * 1.9 + phase(index * 2 + 1)))
    }
}
