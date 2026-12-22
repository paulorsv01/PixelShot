import CoreGraphics

/// Looks like a pixelated picture and is not one.
///
/// Real pixelation keeps the average of every block, which is enough to try letters until they give the same blocks.
/// Here the blocks are made up. All they take from the picture are two of its colours, wherever those were, so two
/// texts that look alike give the same mosaic and there is nothing to work back from.
struct Mosaic {
    /// About how large a block is, in points.
    private static let side: CGFloat = 7
    let area: CGRect
    let scale: CGFloat
    /// Which mosaic of the picture this is, so that two next to each other are different.
    let index: Int

    func draw(over background: PixelBuffer?, in context: CGContext) {
        let (paper, ink) = Self.colors(of: background, in: area)
        let rows = max(2, Int((area.height / (Self.side * scale)).rounded()))
        let side = area.height / CGFloat(rows)
        let columns = max(1, Int((area.width / side).rounded(.up)))
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: area)
        // Opaque under everything, whatever happens with the blocks.
        context.setFillColor(Self.color(paper))
        context.fill(area)
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                let amount = amount(column, row, of: rows)
                let shade = zip(paper, ink).map { $0 + ($1 - $0) * amount }
                context.setFillColor(Self.color(shade))
                let (x, y) = (area.minX + CGFloat(column) * side, area.minY + CGFloat(row) * side)
                // On whole pixels, or a thin line of the picture would show between two blocks.
                context.fill(CGRect(
                    x: x.rounded(), y: y.rounded(), width: (x + side).rounded() - x.rounded(), height: (y + side).rounded() - y.rounded()
                ))
            }
        }
    }

    /// How much of a block is ink: a lot in the middle of a line of words, little around it, and now and then a space.
    private func amount(_ column: Int, _ row: Int, of rows: Int) -> CGFloat {
        let isSpace = Self.random(column, row / 3, index) < 0.12
        let isEdge = rows > 2 && (row == 0 || row == rows - 1)
        let value = Self.random(column, row, index + 1000)
        return isSpace ? value * 0.1 : isEdge ? value * 0.3 : 0.12 + value * 0.62
    }

    /// From 0 to 1, and always the same for the same block.
    private static func random(_ column: Int, _ row: Int, _ index: Int) -> CGFloat {
        var value = UInt64(bitPattern: Int64(column &* 73_856_093 ^ row &* 19_349_663 ^ index &* 83_492_791)) &+ 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return CGFloat((value ^ (value >> 31)) >> 40) / CGFloat(1 << 24)
    }

    private static func color(_ components: [CGFloat]) -> CGColor {
        CGColor(srgbRed: components[0], green: components[1], blue: components[2], alpha: 1)
    }

    /// The most common colour and the one that stands out most from it. Without a picture, or on a plain one, greys.
    private static func colors(of background: PixelBuffer?, in area: CGRect) -> (paper: [CGFloat], ink: [CGFloat]) {
        guard let contrast = background.flatMap({ buffer in
            PixelRect(area.integral).intersection(buffer.bounds).flatMap { buffer.contrast(in: $0) }
        }) else { return ([0.86, 0.86, 0.87], [0.35, 0.35, 0.37]) }
        let paper = contrast.background.components
        // A single colour would be a plain bar.
        let ink = contrast.ratio > 1.3 ? contrast.foreground.components : paper.map { $0 > 0.5 ? $0 * 0.6 : $0 + (1 - $0) * 0.4 }
        return (paper, ink)
    }
}
