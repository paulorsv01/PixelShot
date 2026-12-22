import CoreGraphics
import Foundation
@testable import PixelKit

/// Draws synthetic screens whose exact measurements are known.
struct Canvas {
    let context: CGContext
    let height: Int

    init(width: Int, height: Int, background: CGColor = .white) {
        context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        self.height = height
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }

    func fill(_ rect: PixelRect, _ color: CGColor) {
        context.setFillColor(color)
        context.fill(CGRect(x: rect.x, y: height - rect.maxY, width: rect.width, height: rect.height))
    }

    var image: CGImage { context.makeImage()! }
    var buffer: PixelBuffer { PixelBuffer(image)! }
}

extension CGColor {
    static func gray(_ value: CGFloat) -> CGColor { CGColor(srgbRed: value, green: value, blue: value, alpha: 1) }
    static let blue = CGColor(srgbRed: 0.1, green: 0.4, blue: 0.95, alpha: 1)
}

extension PixelBuffer {
    func color(_ x: Int, _ y: Int) -> [UInt8] {
        let start = (y * width + x) * 4
        return Array(bytes[start ..< start + 4])
    }
}

struct TemporaryFolder: ~Copyable {
    let url = FileManager.default.temporaryDirectory.appending(path: "PixelKitTests-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: url) }
}
