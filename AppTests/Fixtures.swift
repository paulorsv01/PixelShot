import AppKit
import PixelKit
@testable import PixelShot

/// Draws screens whose exact measurements are known, with the origin at the top-left corner.
enum Screens {
    static func image(
        width: Int, height: Int, boxes: [PixelRect], color: CGColor = CGColor(srgbRed: 0.1, green: 0.4, blue: 0.95, alpha: 1)
    ) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(color)
        for box in boxes { context.fill(CGRect(x: box.x, y: height - box.maxY, width: box.width, height: box.height)) }
        return context.makeImage()!
    }

    /// 400 × 300 with two boxes 20 pixels apart and two overlapping windows.
    static func display(id: CGDirectDisplayID = 1, scale: CGFloat = 1) -> FrozenDisplay {
        FrozenDisplay(
            id: id, frame: CGRect(x: 0, y: 0, width: 400 / scale, height: 300 / scale), scale: scale,
            image: image(width: 400, height: 300, boxes: [left, right]), windows: [front, back]
        )
    }

    static let left = PixelRect(x: 40, y: 60, width: 100, height: 50)
    static let right = PixelRect(x: 160, y: 60, width: 100, height: 50)
    static let front = window(10, PixelRect(x: 20, y: 40, width: 200, height: 150), "Notes")
    static let back = window(11, PixelRect(x: 100, y: 20, width: 340, height: 200), "Browser")

    private static func window(_ id: CGWindowID, _ frame: PixelRect, _ app: String) -> FrozenWindow {
        FrozenWindow(id: id, frame: frame, title: "\(app) window", appName: app, bundleIdentifier: nil)
    }
}

extension CGImage {
    func color(_ x: Int, _ y: Int) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(self, in: CGRect(x: -x, y: y - height + 1, width: width, height: height))
        return pixel
    }
}

/// A camera that is always there and only remembers what it was told.
final class FakeFeed: CameraFeed {
    let layer = CALayer()
    var isMirrored = false
    var onLoss: (() -> Void)?
    var calls: [String] = []
    var delay = Duration.zero
    func start() async throws { try await Task.sleep(for: delay) }
    func stop() { calls.append("stop") }
    func record(to _: URL) async throws { calls.append("record") }
    func pauseMovie() { calls.append("pause") }
    func resumeMovie() { calls.append("resume") }
    func finishMovie() async { calls.append("finish") }
}
