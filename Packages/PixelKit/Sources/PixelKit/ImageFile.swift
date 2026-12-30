import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageFileError: LocalizedError {
    case unreadable(URL)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case let .unreadable(url): String(localized: "Can't read an image at \(url.path(percentEncoded: false)).")
        case .encodingFailed: String(localized: "Can't encode the image.")
        }
    }
}

public enum ImageFile {
    public static func read(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = picture(in: source)
        else { throw ImageFileError.unreadable(url) }
        return image
    }

    public static func decode(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(picture)
    }

    /// The way it is meant to be seen. A phone stores a photo as the sensor saw it, and next to it how to turn it.
    private static func picture(in source: CGImageSource) -> CGImage? {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let value = properties?[kCGImagePropertyOrientation] as? UInt32, let orientation = CGImagePropertyOrientation(rawValue: value),
              orientation != .up else { return image }
        let turned = CIImage(cgImage: image).oriented(orientation)
        return CIContext().createCGImage(turned, from: turned.extent, format: .RGBA8, colorSpace: image.colorSpace)
    }

    /// Image pixels per screen point, from the DPI that `png(_:scale:)` writes. Images without one count as 1.
    public static func scale(of data: Data) -> CGFloat {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let dpi = properties[kCGImagePropertyDPIWidth] as? CGFloat, dpi >= 72 else { return 1 }
        return (dpi / 72).rounded()
    }

    /// Stores the scale as DPI, which is how other apps know that a Retina capture is not twice as big.
    public static func png(_ image: CGImage, scale: CGFloat) throws -> Data { try data(image, scale: scale, format: .png) }

    public static func data(_ image: CGImage, scale: CGFloat, format: PictureFormat, quality: Double = 0.85) throws -> Data {
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        // The rounded corners of a window would turn black.
        let image = try format.keepsTransparency || isOpaque ? image : drawn(image, width: image.width, height: image.height, on: .white)
        var properties: [CFString: Any] = [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale]
        // Trying every filter on every row takes almost twice as long and saves next to nothing on a screen.
        if format == .png { properties[kCGImagePropertyPNGDictionary] = [kCGImagePropertyPNGCompressionFilter: IMAGEIO_PNG_FILTER_UP] }
        if format.isLossy { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        return try encode(image, as: format.type, properties: properties)
    }

    public static func thumbnail(_ image: CGImage, maxPixels: Int = 640) throws -> Data {
        try encode(resized(image, maxPixels: maxPixels), as: .png, properties: [:])
    }

    static func resized(_ image: CGImage, maxPixels: Int) throws -> CGImage {
        let ratio = min(1, CGFloat(maxPixels) / CGFloat(max(image.width, image.height)))
        return try drawn(
            image, width: max(1, Int(CGFloat(image.width) * ratio)), height: max(1, Int(CGFloat(image.height) * ratio)),
            in: CGColorSpace(name: CGColorSpace.displayP3)
        )
    }

    /// In its own colours.
    public static func scaled(_ image: CGImage, by factor: CGFloat) throws -> CGImage {
        try drawn(
            image, width: max(1, Int((CGFloat(image.width) * factor).rounded())), height: max(1, Int((CGFloat(image.height) * factor).rounded()))
        )
    }

    private static func drawn(
        _ image: CGImage, width: Int, height: Int, in space: CGColorSpace? = nil, on background: CGColor? = nil
    ) throws -> CGImage {
        let own = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard let space = space ?? own ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: (background == nil ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue
              ) else { throw ImageFileError.encodingFailed }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if let background {
            context.setFillColor(background)
            context.fill(bounds)
        }
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        guard let result = context.makeImage() else { throw ImageFileError.encodingFailed }
        return result
    }

    private static func encode(_ image: CGImage, as type: UTType, properties: [CFString: Any]) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw ImageFileError.encodingFailed
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageFileError.encodingFailed }
        return data as Data
    }
}
