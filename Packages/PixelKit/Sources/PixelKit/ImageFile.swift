import CoreGraphics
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
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ImageFileError.unreadable(url) }
        return image
    }

    public static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Image pixels per screen point, from the DPI that `png(_:scale:)` writes. Images without one count as 1.
    public static func scale(of data: Data) -> CGFloat {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let dpi = properties[kCGImagePropertyDPIWidth] as? CGFloat, dpi >= 72 else { return 1 }
        return (dpi / 72).rounded()
    }

    /// Stores the scale as DPI, which is how other apps know that a Retina capture is not twice as big.
    public static func png(_ image: CGImage, scale: CGFloat) throws -> Data {
        try encode(image, as: .png, properties: [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
        ])
    }

    public static func thumbnail(_ image: CGImage, maxPixels: Int = 640) throws -> Data {
        try encode(resized(image, maxPixels: maxPixels), as: .png, properties: [:])
    }

    static func resized(_ image: CGImage, maxPixels: Int) throws -> CGImage {
        let ratio = min(1, CGFloat(maxPixels) / CGFloat(max(image.width, image.height)))
        let width = max(1, Int(CGFloat(image.width) * ratio))
        let height = max(1, Int(CGFloat(image.height) * ratio))
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { throw ImageFileError.encodingFailed }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = context.makeImage() else { throw ImageFileError.encodingFailed }
        return small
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
