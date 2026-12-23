import CoreGraphics

/// Several pictures in one, next to each other or one below the other.
///
/// Each keeps its pixels, because whoever measures one of them has to find the same numbers. Between them it is
/// transparent, so a backdrop shows through and its shadow falls around each.
public struct JoinedPicture {
    public let images: [CGImage]
    public let isStacked: Bool
    public let spacing: Int

    public init(_ images: [CGImage], isStacked: Bool, spacing: Int) {
        self.images = images
        self.isStacked = isStacked
        self.spacing = max(spacing, 0)
    }

    /// Where each picture is, from the top-left corner.
    public var frames: [PixelRect] {
        var end = 0
        return images.map { image in
            let frame = PixelRect(x: isStacked ? 0 : end, y: isStacked ? end : 0, width: image.width, height: image.height)
            end += (isStacked ? image.height : image.width) + spacing
            return frame
        }
    }

    /// Nil when there is nothing to join, or more than a picture can hold.
    public func render() -> CGImage? {
        let frames = frames
        let width = frames.map(\.maxX).max() ?? 0
        let height = frames.map(\.maxY).max() ?? 0
        guard let space = images.lazy.compactMap(\.colorSpace).first(where: { $0.model == .rgb && $0.supportsOutput }) ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .none
        for (image, frame) in zip(images, frames) {
            context.draw(image, in: CGRect(x: frame.x, y: height - frame.maxY, width: frame.width, height: frame.height))
        }
        return context.makeImage()
    }
}
