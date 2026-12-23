import CoreGraphics
import Foundation

/// RGBA bytes of an image, for code that has to look at individual pixels.
public struct PixelBuffer: Sendable {
    public let width: Int
    public let height: Int
    @usableFromInline let bytes: [UInt8]
    /// What the bytes mean. Without one, they are sRGB.
    let colorSpace: CGColorSpace?
    /// What the bytes were read from, for drawing it instead of looking at it.
    private(set) var image: CGImage?

    public init(width: Int, height: Int, bytes: [UInt8], colorSpace: CGColorSpace? = nil) {
        precondition(bytes.count == width * height * 4, "Expected four bytes per pixel")
        self.width = width
        self.height = height
        self.bytes = bytes
        self.colorSpace = colorSpace
    }

    public init?(_ image: CGImage) { self.init(image, colorSpace: nil) }

    /// `colorSpace` makes the bytes of two images mean the same.
    public init?(_ image: CGImage, colorSpace: CGColorSpace?) {
        let width = image.width
        let height = image.height
        // Keeping the image's own colour space makes the bytes match what is on screen.
        let imageSpace = (colorSpace ?? image.colorSpace).flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard let space = imageSpace ?? CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { storage in
            guard let context = CGContext(
                data: storage.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, bytes: bytes, colorSpace: space)
        self.image = image
    }

    public func makeImage(colorSpace: CGColorSpace?) -> CGImage? {
        guard let space = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    public var bounds: PixelRect { PixelRect(x: 0, y: 0, width: width, height: height) }

    @inlinable func offset(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }

    /// From 0 to 1, weighing the channels as the eye does. Nil outside the image.
    func brightness(x: Int, y: Int) -> Double? {
        guard (0 ..< width).contains(x), (0 ..< height).contains(y) else { return nil }
        let start = offset(x, y)
        return (Double(bytes[start]) * 0.2126 + Double(bytes[start + 1]) * 0.7152 + Double(bytes[start + 2]) * 0.0722) / 255
    }

    /// Largest difference between two pixels in any colour channel.
    @inlinable func difference(_ a: Int, _ b: Int) -> Int {
        var largest = 0
        for channel in 0 ..< 3 {
            largest = max(largest, abs(Int(bytes[a + channel]) - Int(bytes[b + channel])))
        }
        return largest
    }
}
