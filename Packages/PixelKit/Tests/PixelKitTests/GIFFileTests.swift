import Foundation
import ImageIO
import Testing
@testable import PixelKit

struct GIFFileTests {
    @Test func aStillScreenBecomesOneLongGIFFrame() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, SyntheticMovie.green, .blue], to: movie)
        let output = folder.url.appending(path: "movie.gif")
        try await GIFFile.write(FinishedMovie(movie, edit: MovieEdit(keeping: 0.5 ... 3)), options: .init(maxPixels: 80, framesPerSecond: 10), to: output)
        let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        let frames = try (0 ..< CGImageSourceGetCount(source)).map { index in
            let image = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return (try Hue(image), image.width, gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0)
        }
        // Compressed at the same time, and still one after the other in the file.
        let order = frames.map(\.0).reduce(into: [Hue]()) { if $0.last != $1 { $0.append($1) } }
        #expect(order == [.red, .green, .blue])
        #expect(frames.allSatisfy { $0.1 == 80 })
        #expect(frames.count < 12)
        #expect(abs(frames.reduce(0) { $0 + $1.2 } - 2.5) < 0.011)
    }

    @Test func aCancelledGIFLeavesNoFile() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, .blue], to: movie)
        let output = folder.url.appending(path: "movie.gif")
        let task = Task { try await GIFFile.write(FinishedMovie(movie, edit: MovieEdit(duration: 2)), options: .init(), to: output) }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: output.path(percentEncoded: false)))
    }
}
