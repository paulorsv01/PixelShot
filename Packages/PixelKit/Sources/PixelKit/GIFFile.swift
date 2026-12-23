import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns part of a movie into a GIF that repeats forever.
public enum GIFFile {
    public struct Options: Codable, Hashable, Sendable {
        /// The longest side, in pixels. Movies are never enlarged.
        public var maxPixels: Int
        public var framesPerSecond: Int

        public init(maxPixels: Int = 800, framesPerSecond: Int = 15) {
            self.maxPixels = maxPixels
            self.framesPerSecond = framesPerSecond
        }
    }

    /// Reports from 0 to 1 how much is done. Cancelling the task stops it and leaves no file behind.
    public static func write(
        _ movie: URL, range: ClosedRange<TimeInterval>, options: Options, to output: URL,
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws {
        let duration = range.upperBound - range.lowerBound
        let count = max(1, Int((duration * Double(options.framesPerSecond)).rounded()))
        let generator = MovieFile.generator(movie)
        generator.maximumSize = CGSize(width: options.maxPixels, height: options.maxPixels)
        // Half a frame of tolerance avoids decoding a picture again only to land between two.
        let tolerance = MovieFile.time(0.5 / Double(options.framesPerSecond))
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let times = (0 ..< count).map { MovieFile.time(range.lowerBound + duration * Double($0) / Double(count)) }

        var writer: GIFWriter?
        var screen: Screen?
        /// Waits for the next change, because a picture is written together with how long it stays.
        var pending: (image: CGImage, origin: PixelPoint, step: Int)?
        /// Compressing takes the longest and no picture needs another one for it, so a few are done at once, and written in order.
        var compressing: [(picture: Task<CompressedPicture, any Error>, origin: PixelPoint, hundredths: Int)] = []
        // GIF counts in hundredths of a second. Rounding the moments instead of the delays keeps the total right.
        func moment(_ step: Int) -> Int { Int((duration * 100 * Double(step) / Double(count)).rounded()) }
        func compressPending(until step: Int) {
            guard let pending else { return }
            let picture = Task.detached(priority: .userInitiated) { [image = pending.image] in try CompressedPicture(image) }
            compressing.append((picture, pending.origin, moment(step) - moment(pending.step)))
        }
        func write(leaving count: Int) async throws {
            while compressing.count > count {
                let next = compressing.removeFirst()
                try await writer?.add(next.picture.value, at: next.origin, hundredths: next.hundredths)
            }
        }

        do {
            var step = 0
            for await result in generator.images(for: times) {
                try Task.checkCancellation()
                if let image = try? result.image, let pixels = PixelBuffer(image) {
                    if writer == nil { writer = try GIFWriter(output, width: image.width, height: image.height) }
                    if screen == nil { screen = Screen(width: image.width, height: image.height) }
                    // A still screen changes nothing, so it becomes one long picture.
                    if let change = screen?.show(pixels, colorSpace: image.colorSpace) {
                        compressPending(until: step)
                        try await write(leaving: 3)
                        pending = (change.image, change.origin, pending == nil ? 0 : step)
                    }
                }
                step += 1
                progress(Double(step) / Double(count))
            }
            try Task.checkCancellation()
            guard let writer else { throw MovieFileError.unreadable }
            compressPending(until: count)
            try await write(leaving: 0)
            try writer.finish()
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }
}

/// What a player has on screen after the pictures so far.
private struct Screen {
    /// Compressing a video changes still areas a little all the time, which would fill the file for nothing.
    /// Twice as much starts to leave visible traces of what was there before.
    private static let tolerance = 4
    private let width: Int
    private let height: Int
    private var bytes: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        bytes = [UInt8](repeating: 0, count: width * height * 4)
    }

    /// Returns what has to be drawn to go from one picture to the next, with everything else transparent.
    mutating func show(_ next: PixelBuffer, colorSpace: CGColorSpace?) -> (image: CGImage, origin: PixelPoint)? {
        guard next.width == width, next.height == height else { return nil }
        var changes = [UInt8](repeating: 0, count: bytes.count)
        var (minX, minY, maxX, maxY) = (width, height, 0, 0)
        next.bytes.withUnsafeBytes { next in
            bytes.withUnsafeMutableBytes { shown in
                changes.withUnsafeMutableBytes { changes in
                    for y in 0 ..< height {
                        for x in 0 ..< width {
                            let offset = (y * width + x) * 4
                            let pixel = next.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                            guard pixel != shown.loadUnaligned(fromByteOffset: offset, as: UInt32.self) else { continue }
                            var difference = 0
                            for channel in offset ..< offset + 4 {
                                difference = max(difference, abs(Int(next[channel]) - Int(shown[channel])))
                            }
                            guard difference > Self.tolerance else { continue }
                            shown.storeBytes(of: pixel, toByteOffset: offset, as: UInt32.self)
                            changes.storeBytes(of: pixel, toByteOffset: offset, as: UInt32.self)
                            (minX, maxX) = (min(minX, x), max(maxX, x + 1))
                            (minY, maxY) = (min(minY, y), max(maxY, y + 1))
                        }
                    }
                }
            }
        }
        guard maxX > 0 else { return nil }
        let area = PixelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
        let image = PixelBuffer(width: width, height: height, bytes: changes).makeImage(colorSpace: colorSpace)
        return image?.cropping(to: area.cgRect).map { ($0, PixelPoint(x: minX, y: minY)) }
    }
}

/// Puts pictures into a GIF one at a time.
///
/// ImageIO can write the whole file too, but it keeps every picture uncompressed until the end, which takes gigabytes
/// for a minute of video. Here it only compresses each picture, and this puts the results together.
private struct GIFWriter {
    private let file: FileHandle

    init(_ url: URL, width: Int, height: Int) throws {
        try Data().write(to: url)
        file = try FileHandle(forWritingTo: url)
        var header = Data("GIF89a".utf8)
        header.append(littleEndian: width)
        header.append(littleEndian: height)
        // No palette for the whole file, since each picture brings its own.
        header.append(contentsOf: [0, 0, 0])
        header.append(contentsOf: [0x21, 0xFF, 11] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0])
        try file.write(contentsOf: header)
    }

    func add(_ picture: CompressedPicture, at origin: PixelPoint, hundredths: Int) throws {
        // The first bits keep the previous picture on screen, so that it shows through what is transparent.
        var block = Data([0x21, 0xF9, 4, picture.transparentColor == nil ? 0b100 : 0b101])
        block.append(littleEndian: hundredths)
        block.append(contentsOf: [picture.transparentColor ?? 0, 0, 0x2C])
        for value in [origin.x, origin.y, picture.width, picture.height] { block.append(littleEndian: value) }
        block.append(0x80 | picture.paletteSize)
        block.append(picture.palette)
        block.append(picture.pixels)
        try file.write(contentsOf: block)
    }

    func finish() throws {
        try file.write(contentsOf: [0x3B])
        try file.close()
    }
}

/// The palette and the compressed pixels of a GIF with a single picture.
private struct CompressedPicture {
    let width: Int
    let height: Int
    let palette: Data
    /// The three bits that say how long the palette is.
    let paletteSize: UInt8
    let transparentColor: UInt8?
    let pixels: Data

    init(_ image: CGImage) throws {
        (width, height) = (image.width, image.height)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil) else {
            throw MovieFileError.exportFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw MovieFileError.exportFailed }

        let bytes = [UInt8](data as Data)
        var palette = Data()
        var paletteSize: UInt8 = 0
        func readPalette(flags: UInt8, at start: Int) -> Int {
            guard flags & 0x80 != 0 else { return start }
            paletteSize = flags & 0b111
            let end = start + 3 << (Int(paletteSize) + 1)
            palette = Data(bytes[start ..< end])
            return end
        }
        /// Data comes in pieces, each after its length, until an empty one.
        func skipPieces(from start: Int) -> Int {
            var position = start
            while bytes[position] != 0 { position += Int(bytes[position]) + 1 }
            return position + 1
        }

        var position = readPalette(flags: bytes[10], at: 13)
        var transparentColor: UInt8?
        while bytes[position] == 0x21 {
            if bytes[position + 1] == 0xF9, bytes[position + 3] & 1 != 0 { transparentColor = bytes[position + 6] }
            position = skipPieces(from: position + 2)
        }
        guard bytes[position] == 0x2C else { throw MovieFileError.exportFailed }
        position = readPalette(flags: bytes[position + 9], at: position + 10)
        pixels = Data(bytes[position ..< skipPieces(from: position + 1)])
        self.palette = palette
        self.paletteSize = paletteSize
        self.transparentColor = transparentColor
    }
}

private extension Data {
    mutating func append(littleEndian value: Int) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8 & 0xFF))
    }
}
