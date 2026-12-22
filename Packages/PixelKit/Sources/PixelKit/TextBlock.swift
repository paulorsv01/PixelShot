import CoreGraphics
import CoreText
import Foundation

/// Text broken into lines, with the same measures wherever it is drawn.
struct TextBlock {
    let size: CGSize
    private let lines: [CTLine]
    private let lineHeight: CGFloat
    /// From the top of a line. On a whole pixel, which is also where a text view puts it.
    private let baseline: CGFloat

    init(_ string: String, font: CTFont, color: LayerColor, width: CGFloat? = nil) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        let framesetter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let area = CGRect(x: 0, y: 0, width: max(1, width ?? 100_000), height: 100_000)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), CGPath(rect: area, transform: nil), nil)
        lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        lineHeight = Self.lineHeight(of: font)
        baseline = lineHeight - CTFontGetDescent(font).rounded()
        let widest = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth($0) }.max() ?? 0
        size = CGSize(width: ceil(widest), height: CGFloat(max(1, lines.count)) * lineHeight)
    }

    static func lineHeight(of font: CTFont) -> CGFloat { ceil(CTFontGetAscent(font) + CTFontGetDescent(font)) }

    /// Expects a context whose origin is at the top left.
    func draw(at origin: CGPoint, in context: CGContext) {
        for (index, line) in lines.enumerated() {
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y + CGFloat(index) * lineHeight + baseline)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    func draw(center: CGPoint, in context: CGContext) {
        draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), in: context)
    }
}
