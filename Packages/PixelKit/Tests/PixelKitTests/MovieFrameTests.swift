import CoreImage
import Foundation
import Testing
@testable import PixelKit

struct MovieFrameTests {
    /// Red, green, blue and black, clockwise from the top-left.
    private let screen: CGImage = {
        let canvas = Canvas(width: 200, height: 100)
        canvas.fill(PixelRect(x: 0, y: 0, width: 100, height: 50), SyntheticMovie.red)
        canvas.fill(PixelRect(x: 100, y: 0, width: 100, height: 50), SyntheticMovie.green)
        canvas.fill(PixelRect(x: 100, y: 50, width: 100, height: 50), .blue)
        canvas.fill(PixelRect(x: 0, y: 50, width: 100, height: 50), .gray(0))
        return canvas.image
    }()

    private func paint(_ look: MovieLook, maxPixels: Int? = nil, at time: TimeInterval = 0) throws -> PixelBuffer {
        let frame = MovieFrame(look, width: 200, height: 100, scale: 1, maxPixels: maxPixels, poster: screen)
        let picture = frame.paint(CIImage(cgImage: screen), camera: nil, at: time)
        let image = try #require(CIContext().createCGImage(picture, from: CGRect(origin: .zero, size: frame.size)))
        return try #require(PixelBuffer(image))
    }

    @Test func aCropKeepsExactlyItsPixels() throws {
        var look = MovieLook()
        look.crop = PixelRect(x: 90, y: 10, width: 41, height: 60)
        let picture = try paint(look)
        // Encoders refuse odd numbers.
        #expect(picture.width == 40 && picture.height == 60)
        let original = try #require(PixelBuffer(screen))
        for (x, y) in [(0, 0), (9, 39), (10, 39), (10, 40), (39, 59)] {
            #expect(picture.color(x, y) == original.color(x + 90, y + 10), "at \(x), \(y)")
        }
    }

    @Test func aBackdropSurroundsThePictureInItsRatio() throws {
        var look = MovieLook()
        look.backdrop = Backdrop(fill: .windowColor, padding: 0.1, ratio: .square)
        let picture = try paint(look)
        #expect(picture.width == 240 && picture.height == 240)
        #expect(picture.color(120 - 50, 95) == [230, 26, 26, 255])
        #expect(picture.color(120 + 50, 145) == [26, 102, 242, 255])
        // The corner is round, so what is around the picture reaches into it.
        #expect(picture.color(21, 71) != [230, 26, 26, 255])
        #expect(picture.color(2, 2) == picture.color(237, 2))
    }

    @Test func aSmallerPictureIsTheSameOne() throws {
        var look = MovieLook()
        look.backdrop = Backdrop(fill: .windowColor, padding: 0.1, ratio: .square)
        let picture = try paint(look, maxPixels: 120)
        #expect(picture.width == 120 && picture.height == 120)
        #expect(picture.color(60 - 25, 47) == [230, 26, 26, 255])
        #expect(picture.color(60 + 25, 73) == [26, 102, 242, 255])
    }

    /// Two different texts can't be told apart by what covers them, and neither can the pictures of a movie.
    @Test func aCoverHidesItsAreaWhileItLastsAndTakesNothingFromIt() throws {
        var look = MovieLook()
        let id = look.addCover(PixelRect(x: 80, y: 20, width: 40, height: 60), isSolid: false)
        look.startCover(id, at: 2, duration: 10)
        look.endCover(id, at: 4, duration: 10)
        #expect(try paint(look, at: 1.9).bytes == paint(MovieLook()).bytes)
        #expect(try paint(look, at: 4).bytes == paint(MovieLook()).bytes)
        let covered = try paint(look, at: 3), original = try paint(MovieLook())
        #expect(covered.color(79, 50) == original.color(79, 50) && covered.color(120, 50) == original.color(120, 50))
        for y in stride(from: 20, to: 80, by: 7) { for x in stride(from: 80, to: 120, by: 7) {
            #expect(covered.color(x, y) != original.color(x, y), "at \(x), \(y)")
        } }
    }

    @Test func aCoverWithoutAnEndIsOnTheLastPictureToo() {
        var look = MovieLook()
        let id = look.addCover(PixelRect(x: 0, y: 0, width: 10, height: 10), isSolid: true)
        look.endCover(id, at: 9.99, duration: 10)
        #expect(look.covers[0].isShown(at: 10.02))
        look.moveCover(id, to: 3, duration: 10)
        #expect(look.covers[0].start == 0 && look.covers[0].end == nil)
        look.endCover(id, at: 6, duration: 10)
        look.moveCover(id, to: 3, duration: 10)
        #expect(look.covers[0].start == 3 && look.covers[0].end == 9)
    }

    @Test func aCoveredMovieHasNothingLeftUnderTheCover() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, SyntheticMovie.green], to: movie)
        var edit = MovieEdit(duration: 2)
        _ = edit.look.addCover(PixelRect(x: 60, y: 40, width: 40, height: 40), isSolid: true)
        let output = folder.url.appending(path: "output.mp4")
        try await MovieFile.write(FinishedMovie(movie, edit: edit), to: output)
        for time in [0, 0.95, 1.05, 1.95] {
            let picture = try #require(try await PixelBuffer(MovieFile.frame(output, at: time)))
            #expect(picture.color(80, 60).prefix(3).allSatisfy { $0 < 45 }, "at \(time) s")
            #expect(picture.color(20, 20).contains { $0 > 150 }, "at \(time) s")
        }
    }

    @Test func theFileHasTheSizeAndThePictureOfTheEdit() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, SyntheticMovie.green, .blue], audioTracks: 1, to: movie)
        var edit = MovieEdit(keeping: 1 ... 3)
        edit.look.crop = PixelRect(x: 0, y: 0, width: 80, height: 80)
        edit.look.backdrop = Backdrop(fill: .windowColor, padding: 0.25, ratio: .wide)
        let output = folder.url.appending(path: "output.mp4")
        try await MovieFile.write(FinishedMovie(movie, edit: edit), to: output)
        let details = try await MovieFile.details(output)
        #expect(details.width == 212 && details.height == 120 && abs(details.duration - 2) < 0.05)
        #expect(try await Hue(MovieFile.frame(output, at: 0.5)) == .green)
        #expect(try await Hue(MovieFile.frame(output, at: 1.5)) == .blue)
        #expect(try await MovieFile.audioTrackCount(output) == 1)
        // The first frame of a finished movie is what stands for it in the history.
        #expect(try await MovieFile.frame(FinishedMovie(movie, edit: edit)).width == 212)
    }
}
