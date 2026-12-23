import CoreImage
import CoreImage.CIFilterBuiltins

/// Puts each picture of a recording into the finished one: only the part that stays, on its backdrop.
struct MovieFrame: MoviePainter {
    /// Of the finished movie.
    let size: CGSize
    /// The part of the recording that stays, from its lower left corner.
    private let visible: CGRect
    /// Where that part goes, from the lower left corner.
    private let target: CGRect
    /// Nil without a backdrop.
    private let surroundings: (plate: CIImage, mask: CIImage)?

    init(
        _ look: MovieLook, width: Int, height: Int, scale: CGFloat, maxPixels: Int?, poster: CGImage, wallpaper: CGImage?
    ) {
        let full = look.layout(width: width, height: height, scale: scale)
        let shrink = maxPixels.map { min(1, CGFloat($0) / max(full.canvas.width, full.canvas.height)) } ?? 1
        size = CGSize(width: full.canvas.width * shrink, height: full.canvas.height * shrink).even
        let content = full.content.applying(CGAffineTransform(scaleX: shrink, y: shrink))
        target = CGRect(x: content.minX, y: size.height - content.maxY, width: content.width, height: content.height)
        let picture = CGRect(x: 0, y: 0, width: width, height: height)
        let kept = (look.crop?.cgRect ?? picture).intersection(picture)
        visible = CGRect(x: kept.minX, y: picture.height - kept.maxY, width: kept.width, height: kept.height)

        let layout = ShotRenderer.Layout(canvas: size, content: content, cornerRadius: full.cornerRadius * shrink)
        guard look.backdrop.fill != .none, let plate = ShotRenderer(scale: scale * shrink).plate(
            for: layout, backdrop: look.backdrop, source: poster, wallpaper: wallpaper
        ) else {
            surroundings = nil
            return
        }
        let mask = CIFilter.roundedRectangleGenerator()
        mask.extent = target
        mask.radius = Float(layout.cornerRadius)
        mask.color = .white
        surroundings = mask.outputImage.map { (CIImage(cgImage: plate), $0) }
    }

    func paint(_ screen: CIImage, camera _: CIImage?, at _: TimeInterval) -> CIImage {
        let zoom = target.width / visible.width
        let picture = screen.cropped(to: visible).clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -visible.minX, y: -visible.minY))
            .transformed(by: CGAffineTransform(scaleX: zoom, y: zoom), highQualityDownsample: true)
            .transformed(by: CGAffineTransform(translationX: target.minX, y: target.minY))
        guard let surroundings else { return picture.cropped(to: CGRect(origin: .zero, size: size)) }
        let blend = CIFilter.blendWithAlphaMask()
        blend.inputImage = picture
        blend.backgroundImage = surroundings.plate
        blend.maskImage = surroundings.mask
        return blend.outputImage ?? surroundings.plate
    }
}
