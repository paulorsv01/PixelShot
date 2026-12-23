import CoreGraphics

/// Fills an area with what is around it, as if nothing had been there.
///
/// It only looks at the pixels next to the area, so nothing of what was inside can be left. They are not all fine to look at: the
/// ones under another redaction are what that one hides.
struct Eraser {
    let area: PixelRect
    let hidden: [PixelRect]

    private typealias Color = SIMD4<Float>

    func draw(over background: PixelBuffer?, in context: CGContext) {
        let frame = area.cgRect
        guard let background, let visible = area.intersection(background.bounds) else { return }
        let left = side(background, count: visible.height) { PixelPoint(x: visible.x - 1, y: visible.y + $0) }
        let right = side(background, count: visible.height) { PixelPoint(x: visible.maxX, y: visible.y + $0) }
        let top = side(background, count: visible.width) { PixelPoint(x: visible.x + $0, y: visible.y - 1) }
        let bottom = side(background, count: visible.width) { PixelPoint(x: visible.x + $0, y: visible.maxY) }
        let paper = Self.middle(of: [left, right, top, bottom].compactMap(\.self).flatMap(\.self)) ?? Color(219, 219, 222, 255)
        let rows = Self.strands(left, right, count: visible.height, paper: paper)
        let columns = Self.strands(top, bottom, count: visible.width, paper: paper)

        // The first row is the lowest one here.
        var bytes = [UInt8](repeating: 255, count: visible.width * visible.height * 4)
        bytes.withUnsafeMutableBufferPointer { bytes in
            for y in 0 ..< visible.height {
                let row = rows[y]
                let down = (Float(y) + 0.5) / Float(visible.height)
                for x in 0 ..< visible.width {
                    let column = columns[x]
                    let along = (Float(x) + 0.5) / Float(visible.width)
                    let across = row.weight * Self.pull(along), upright = column.weight * Self.pull(down)
                    let color = across + upright > 0
                        ? (row.color(at: along) * across + column.color(at: down) * upright) / (across + upright) : paper
                    let start = ((visible.height - 1 - y) * visible.width + x) * 4
                    for channel in 0 ..< 4 { bytes[start + channel] = UInt8(max(0, min(255, color[channel].rounded()))) }
                }
            }
        }
        guard let image = PixelBuffer(width: visible.width, height: visible.height, bytes: bytes).makeImage(colorSpace: background.colorSpace)
        else { return }
        context.saveGState()
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(image, in: visible.cgRect.intersection(frame))
        context.restoreGState()
    }

    /// The closer a side is, the more it counts.
    private static func pull(_ place: Float) -> Float { 1 / max(min(place, 1 - place), 0.01) }

    /// Two pixels across from each other, and how much what is between them has to do with them.
    private struct Strand {
        private let from: Color
        private let to: Color
        let weight: Float

        /// `usual` is what each side mostly looks like.
        init(_ first: Color?, _ second: Color?, usual: (from: Color, to: Color), paper: Color) {
            guard var from = first ?? second, var to = second ?? first else {
                (self.from, self.to, weight) = (paper, paper, 0)
                return
            }
            // Something that touches both sides is a line that goes on. On only one of them, it is a word that ends there.
            if Self.distance(from, to) > Self.noticeable {
                if Self.distance(from, usual.from) > Self.noticeable { from = usual.from }
                if Self.distance(to, usual.to) > Self.noticeable { to = usual.to }
            }
            (self.from, self.to) = (from, to)
            let agreement = 1 / (1 + Self.distance(self.from, self.to) / 6)
            let stands = min(Self.distance(self.from, paper), Self.distance(self.to, paper))
            weight = agreement * agreement * (1 + stands)
        }

        private static let noticeable: Float = 16

        func color(at place: Float) -> Color { from + (to - from) * place }

        private static func distance(_ a: Color, _ b: Color) -> Float {
            let difference = a - b
            return max(abs(difference.x), abs(difference.y), abs(difference.z), abs(difference.w))
        }
    }

    private static func strands(_ first: [Color]?, _ second: [Color]?, count: Int, paper: Color) -> [Strand] {
        let usual = (from: first.flatMap(middle) ?? paper, to: second.flatMap(middle) ?? paper)
        return (0 ..< count).map { Strand(first?[$0], second?[$0], usual: usual, paper: paper) }
    }

    /// Nil when none of it can be seen. What is hidden takes the colour of what comes before it, or else after it.
    private func side(_ background: PixelBuffer, count: Int, _ place: (Int) -> PixelPoint) -> [Color]? {
        let neighbours = hidden.filter { $0 != area }
        var colors: [Color?] = (0 ..< count).map { index in
            let point = place(index)
            guard background.bounds.contains(point), !neighbours.contains(where: { $0.contains(point) }) else { return nil }
            let start = background.offset(point.x, point.y)
            return Color((0 ..< 4).map { Float(background.bytes[start + $0]) })
        }
        guard let first = colors.compactMap(\.self).first else { return nil }
        var last = first
        for index in colors.indices {
            last = colors[index] ?? last
            colors[index] = last
        }
        return colors.compactMap(\.self)
    }

    private static func middle(of colors: [Color]) -> Color? {
        guard !colors.isEmpty else { return nil }
        return Color((0 ..< 4).map { channel in colors.map { $0[channel] }.sorted()[colors.count / 2] })
    }
}
