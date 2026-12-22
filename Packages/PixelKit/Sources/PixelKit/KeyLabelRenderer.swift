import CoreGraphics
import CoreText

/// Draws pressed keys as the caps of a keyboard. The same picture goes on the screen and into the video.
public struct KeyLabelRenderer: Sendable {
    /// Pixels per point.
    public let scale: CGFloat
    /// The height of a cap, in points.
    public let capHeight: CGFloat

    /// Smaller over a small area, where keys as large as usual would cover what is being shown.
    public init(areaHeight: CGFloat, scale: CGFloat) {
        self.scale = scale
        capHeight = min(max(areaHeight * 0.075, 22), 40).rounded()
    }

    /// How far from the lower edge of the area, in points.
    public var margin: CGFloat { (capHeight * 0.7).rounded() }

    private var padding: CGFloat { (capHeight * 0.2).rounded() }
    private var gap: CGFloat { (capHeight * 0.12).rounded() }

    public func image(of label: KeyTrack.Label) -> CGImage? {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, capHeight * 0.5 * scale, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, capHeight * 0.5 * scale, nil)
        let height = capHeight * scale
        let caps = label.caps.map { TextBlock($0, font: font, color: .white) }
        // Square until the words need more.
        let widths = caps.map { max(height, ($0.size.width + height * 0.6).rounded(.up)) }
        let count = label.count > 1 ? TextBlock("×\(label.count)", font: font, color: .white) : nil
        let countWidth = count.map { $0.size.width + height * 0.4 } ?? 0
        let (padding, gap) = (padding * scale, gap * scale)
        let size = CGSize(
            width: (widths.reduce(0, +) + gap * CGFloat(widths.count - 1) + countWidth + padding * 2).rounded(.up), height: height + padding * 2
        )
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        let radius = height * 0.24
        func fill(_ rect: CGRect, radius: CGFloat, white: CGFloat, alpha: CGFloat) {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.setFillColor(CGColor(srgbRed: white, green: white, blue: white, alpha: alpha))
            context.fillPath()
        }
        fill(CGRect(origin: .zero, size: size), radius: radius + padding, white: 0.06, alpha: 0.82)
        // Keeps its shape over something as dark as the label.
        let edge = CGRect(origin: .zero, size: size).insetBy(dx: scale / 2, dy: scale / 2)
        context.addPath(CGPath(roundedRect: edge, cornerWidth: radius + padding, cornerHeight: radius + padding, transform: nil))
        context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22))
        context.setLineWidth(scale)
        context.strokePath()
        var left = padding
        for (cap, width) in zip(caps, widths) {
            fill(CGRect(x: left, y: padding, width: width, height: height), radius: radius, white: 1, alpha: 0.16)
            cap.draw(center: CGPoint(x: left + width / 2, y: size.height / 2), in: context)
            left += width + gap
        }
        if let count {
            context.setAlpha(0.75)
            count.draw(center: CGPoint(x: left - gap + countWidth / 2, y: size.height / 2), in: context)
        }
        return context.makeImage()
    }
}
