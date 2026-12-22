import CoreGraphics

/// Where two images of the same size differ.
public struct ImageComparison: Sendable {
    public let differentPixels: Int
    public let totalPixels: Int
    /// The smallest rectangle around every difference. Nil when there is none.
    public let bounds: PixelRect?
    /// One for each thing that changed, from top to bottom. What is close together counts as one thing.
    public let regions: [PixelRect]
    /// The first image faded out, with the differences in red.
    public let overlay: PixelBuffer

    /// What changed between two pictures, in what both of them have when one is larger. Their top-left corners match.
    public static func regions(from before: CGImage, to after: CGImage, tolerance: Int) -> [PixelRect]? {
        let shared = CGRect(x: 0, y: 0, width: min(before.width, after.width), height: min(before.height, after.height))
        guard let first = before.cropping(to: shared).flatMap({ PixelBuffer($0, colorSpace: after.colorSpace) }),
              let second = after.cropping(to: shared).flatMap({ PixelBuffer($0) }) else { return nil }
        return ImageComparison(first, second, tolerance: tolerance)?.regions
    }

    /// Returns nil when the sizes don't match, because then no pixel has a clear counterpart.
    public init?(_ first: PixelBuffer, _ second: PixelBuffer, tolerance: Int = 0) {
        guard first.width == second.width, first.height == second.height else { return nil }
        let (width, height) = (first.width, first.height)
        var overlay = first.bytes
        var cells = Cells(width: width, height: height)
        var count = 0
        overlay.withUnsafeMutableBufferPointer { overlay in
            second.bytes.withUnsafeBufferPointer { other in
                for y in 0 ..< height {
                    var offset = first.offset(0, y)
                    for x in 0 ..< width {
                        var largest = 0
                        for channel in 0 ..< 4 {
                            largest = max(largest, abs(Int(overlay[offset + channel]) - Int(other[offset + channel])))
                        }
                        if largest > tolerance {
                            count += 1
                            cells.add(x, y)
                            (overlay[offset], overlay[offset + 1], overlay[offset + 2]) = (230, 40, 50)
                        } else {
                            for channel in 0 ..< 3 { overlay[offset + channel] = UInt8(191 + Int(overlay[offset + channel]) / 4) }
                        }
                        overlay[offset + 3] = 255
                        offset += 4
                    }
                }
            }
        }
        differentPixels = count
        totalPixels = width * height
        regions = cells.regions
        bounds = regions.union
        self.overlay = PixelBuffer(width: width, height: height, bytes: overlay)
    }
}

/// Joins pixels into things. Going from cell to cell instead of from pixel to pixel keeps the letters of a word together.
private struct Cells {
    private static let size = 24
    private let columns: Int
    private let rows: Int
    /// The smallest rectangle around the differences inside of each cell.
    private var found: [PixelRect?]

    init(width: Int, height: Int) {
        columns = (width + Self.size - 1) / Self.size
        rows = (height + Self.size - 1) / Self.size
        found = Array(repeating: nil, count: columns * rows)
    }

    mutating func add(_ x: Int, _ y: Int) {
        let index = y / Self.size * columns + x / Self.size
        guard let known = found[index] else { return found[index] = PixelRect(x: x, y: y, width: 1, height: 1) }
        found[index] = PixelRect(minX: min(known.x, x), minY: min(known.y, y), maxX: max(known.maxX, x + 1), maxY: max(known.maxY, y + 1))
    }

    var regions: [PixelRect] {
        var left = found
        var regions: [PixelRect] = []
        for start in left.indices {
            guard var region = left[start] else { continue }
            left[start] = nil
            var waiting = [start]
            while let index = waiting.popLast() {
                let (column, row) = (index % columns, index / columns)
                for y in max(0, row - 1) ... min(rows - 1, row + 1) {
                    for x in max(0, column - 1) ... min(columns - 1, column + 1) {
                        guard let next = left[y * columns + x] else { continue }
                        left[y * columns + x] = nil
                        region = [region, next].union ?? region
                        waiting.append(y * columns + x)
                    }
                }
            }
            regions.append(region)
        }
        return regions.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
    }
}
