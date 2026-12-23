import CoreGraphics
import Foundation
import Testing
@testable import PixelKit

struct DrawingTrackTests {
    private func drawing(_ rect: CGRect) -> Drawing {
        Drawing(layers: [Layer(content: .rectangle(rect), style: .init(color: .blue, isFilled: true))], accent: .yellow)
    }

    /// While a recording is paused its clock stands still, and only what is there when it goes on is part of the video.
    @Test func onlyTheLastChangeOfAMomentCounts() {
        var track = DrawingTrack()
        let (first, second) = (drawing(CGRect(x: 0, y: 0, width: 9, height: 9)), drawing(CGRect(x: 5, y: 5, width: 9, height: 9)))
        track.show(first, at: 1)
        track.show(second, at: 1)
        #expect(track.drawing(at: 0.9) == nil)
        #expect(track.drawing(at: 1) == second)
        track.show(first, at: 3)
        #expect(track.drawing(at: 2.9) == second)
        #expect(track.drawing(at: 9) == first)
    }

    /// A window is recorded without what floats over it, so a drawing only exists if it is written into the file.
    @Test func aDrawingIsInTheMovieForAsLongAsItWasOnTheScreen() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, SyntheticMovie.red, SyntheticMovie.red], audioTracks: 1, to: movie)
        var track = DrawingTrack()
        track.show(drawing(CGRect(x: 10, y: 10, width: 40, height: 30)), at: 1)
        track.show(Drawing(accent: .yellow), at: 2)
        let output = folder.url.appending(path: "output.mp4")
        try await MovieFile.addOverlays(drawings: track, to: movie, scale: 1, framesPerSecond: 10, output: output)
        func hue(_ x: Int, _ y: Int, at seconds: Double) async throws -> Hue {
            try await Hue(#require(MovieFile.frame(output, at: seconds).cropping(to: CGRect(x: x, y: y, width: 4, height: 4))))
        }
        #expect(try await hue(28, 22, at: 0.5) == .red)
        #expect(try await hue(28, 22, at: 1.5) == .blue)
        // As far from the lower end as it was from the upper one.
        #expect(try await hue(28, 95, at: 1.5) == .red)
        #expect(try await hue(28, 22, at: 2.5) == .red)
        #expect(try await MovieFile.audioTrackCount(output) == 1)
    }
}
