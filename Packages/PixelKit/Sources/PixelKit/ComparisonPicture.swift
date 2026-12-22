import CoreGraphics

/// Two pictures next to each other, for whoever has to see what changed and only gets one image.
public struct ComparisonPicture {
    public let before: CGImage
    public let after: CGImage
    /// Outlined on both sides.
    public let regions: [PixelRect]
    public let scale: CGFloat

    public init(before: CGImage, after: CGImage, regions: [PixelRect] = [], scale: CGFloat) {
        self.before = before
        self.after = after
        self.regions = regions
        self.scale = scale
    }

    public func render(titles: (before: String, after: String)) -> CGImage? {
        let margin = 24 * scale
        let header = 36 * scale
        let size = CGSize(
            width: margin * 3 + CGFloat(before.width + after.width),
            height: margin * 2 + header + CGFloat(max(before.height, after.height))
        )
        guard let space = after.colorSpace.flatMap({ $0.model == .rgb && $0.supportsOutput ? $0 : nil }) ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        // Between white and black pages, so that the edges of both show.
        context.setFillColor(gray: 0.9, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        var left = margin
        for (image, title) in [(before, titles.before), (after, titles.after)] {
            let frame = CGRect(x: left, y: size.height - margin - header - CGFloat(image.height), width: CGFloat(image.width), height: CGFloat(image.height))
            context.draw(image, in: frame)
            context.saveGState()
            // From here on, positions are pixels of the picture, from its top-left corner.
            context.translateBy(x: frame.minX, y: frame.maxY)
            context.scaleBy(x: 1, y: -1)
            Self.outline(regions, scale: scale, in: context)
            let title = TextBlock(title, font: ShotRenderer(scale: scale).font(size: 17 * scale, isHandDrawn: false), color: .black)
            title.draw(center: CGPoint(x: title.size.width / 2, y: -header / 2 - 4 * scale), in: context)
            context.restoreGState()
            left = frame.maxX + margin
        }
        return context.makeImage()
    }

    /// Expects a context whose origin is at the top left. Around what changed and not over it.
    public static func outline(_ regions: [PixelRect], scale: CGFloat, in context: CGContext) {
        for region in regions {
            let frame = region.cgRect.insetBy(dx: -5 * scale, dy: -5 * scale)
            let path = CGPath(roundedRect: frame, cornerWidth: 5 * scale, cornerHeight: 5 * scale, transform: nil)
            context.addPath(path)
            context.setFillColor(LayerColor.yellow.cgColor.copy(alpha: 0.10) ?? LayerColor.yellow.cgColor)
            context.fillPath()
            // The dark edge keeps the yellow line in sight on a white page.
            for (color, width) in [(LayerColor.black.cgColor.copy(alpha: 0.55), 2.5), (LayerColor.yellow.cgColor, 1)] {
                context.addPath(path)
                context.setStrokeColor(color ?? LayerColor.black.cgColor)
                context.setLineWidth(width * scale)
                context.strokePath()
            }
        }
    }
}
