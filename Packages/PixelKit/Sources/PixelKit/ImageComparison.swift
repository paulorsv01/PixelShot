import CoreGraphics

/// Where two images of the same size differ.
public struct ImageComparison: Sendable {
    public let differentPixels: Int
    public let totalPixels: Int
    /// The smallest rectangle around every difference. Nil when there is none.
    public let bounds: PixelRect?
    /// The first image faded out, with the differences in red.
    public let overlay: PixelBuffer

    /// Returns nil when the sizes don't match, because then no pixel has a clear counterpart.
    public init?(_ first: PixelBuffer, _ second: PixelBuffer, tolerance: Int = 0) {
        guard first.width == second.width, first.height == second.height else { return nil }
        var overlay = first.bytes
        var count = 0
        var minX = first.width, minY = first.height, maxX = 0, maxY = 0
        for y in 0 ..< first.height {
            for x in 0 ..< first.width {
                let offset = first.offset(x, y)
                var largest = 0
                for channel in 0 ..< 4 {
                    largest = max(largest, abs(Int(first.bytes[offset + channel]) - Int(second.bytes[offset + channel])))
                }
                if largest > tolerance {
                    count += 1
                    (minX, maxX) = (min(minX, x), max(maxX, x + 1))
                    (minY, maxY) = (min(minY, y), max(maxY, y + 1))
                    overlay.replaceSubrange(offset ..< offset + 4, with: [230, 40, 50, 255])
                } else {
                    for channel in 0 ..< 3 { overlay[offset + channel] = UInt8(191 + Int(overlay[offset + channel]) / 4) }
                    overlay[offset + 3] = 255
                }
            }
        }
        differentPixels = count
        totalPixels = first.width * first.height
        bounds = count == 0 ? nil : PixelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
        self.overlay = PixelBuffer(width: first.width, height: first.height, bytes: overlay)
    }
}
