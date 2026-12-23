import CoreGraphics
import Foundation
import Testing
@testable import PixelKit

struct CameraLookTests {
    private let display = CGSize(width: 1512, height: 982)

    @Test func theCameraStaysInItsCornerOfAnyArea() {
        var look = CameraLook()
        look.move(to: CGPoint(x: -500, y: 5000), in: display)
        for area in [display, CGSize(width: 640, height: 400), CGSize(width: 300, height: 900)] {
            let frame = look.frame(in: area)
            #expect(frame.minX == area.height - frame.maxY, "in \(area)")
            #expect(frame.midX < area.width / 2 && frame.midY > area.height / 2, "in \(area)")
        }
    }

    /// Where somebody drops it is where it has to be, and not a bit away.
    @Test func draggingLeavesItWhereItWasDropped() {
        var look = CameraLook()
        look.move(to: CGPoint(x: 400, y: 300), in: display)
        let frame = look.frame(in: display)
        #expect(abs(frame.minX - 400) < 0.01 && abs(frame.minY - 300) < 0.01)
    }

    @Test(arguments: CameraLook.Shape.allCases, CameraLook.Size.allCases)
    func itFitsInATinyArea(shape: CameraLook.Shape, size: CameraLook.Size) {
        var look = CameraLook()
        (look.shape, look.size) = (shape, size)
        for area in [CGSize(width: 90, height: 60), CGSize(width: 60, height: 700), CGSize(width: 900, height: 50)] {
            #expect(CGRect(origin: .zero, size: area).contains(look.frame(in: area)), "in \(area)")
        }
    }
}

struct CameraTrackTests {
    private func placement(x: CGFloat, opacity: CGFloat = 1) -> CameraTrack.Placement {
        .init(frame: CGRect(x: x, y: 0, width: 0.2, height: 0.2), roundness: 0.5, opacity: opacity, isMirrored: false)
    }

    @Test func aMoveTakesItsTimeAndAnotherOneStartsFromWhereItIs() throws {
        var track = CameraTrack()
        track.move(to: placement(x: 0), at: 0)
        track.move(to: placement(x: 0.8), at: 2, over: 1)
        #expect(track.placement(at: 1.9)?.frame.minX == 0)
        #expect(try abs(#require(track.placement(at: 2.5)).frame.minX - 0.4) < 0.001)
        #expect(track.placement(at: 5)?.frame.minX == 0.8)
        track.move(to: placement(x: 0), at: 2.5, over: 1)
        #expect(try abs(#require(track.placement(at: 2.5)).frame.minX - 0.4) < 0.001)
    }

    /// A window is recorded without what floats over it, so the camera only exists if it is written into the file.
    @Test func theCameraIsWrittenIntoAMovieInItsShape() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, SyntheticMovie.red, SyntheticMovie.red], audioTracks: 1, to: movie)
        let face = folder.url.appending(path: "camera.mp4")
        // One second earlier than the recording, whose first second is blue and whose second one is green.
        try await SyntheticMovie.write([SyntheticMovie.red, .blue, SyntheticMovie.green, SyntheticMovie.green], to: face)
        var track = CameraTrack()
        track.move(to: .init(frame: CGRect(x: 0.5, y: 0, width: 0.375, height: 0.5), roundness: 0.5, isMirrored: true), at: 0)
        track.move(to: .init(frame: CGRect(x: 0.5, y: 0, width: 0.375, height: 0.5), roundness: 0.5, opacity: 0, isMirrored: true), at: 2)
        let output = folder.url.appending(path: "output.mp4")
        try await MovieFile.addOverlays(
            camera: .init(url: face, lead: 1, track: track), to: movie, scale: 1, framesPerSecond: 30, output: output
        )
        #expect(try await abs(MovieFile.details(output).duration - 3) < 0.1)
        #expect(try await MovieFile.audioTrackCount(output) == 1)
        func hue(_ x: Int, _ y: Int, at seconds: Double) async throws -> Hue {
            try await Hue(#require(MovieFile.frame(output, at: seconds).cropping(to: CGRect(x: x, y: y, width: 4, height: 4))))
        }
        // The middle of the camera, a corner outside of its circle, and the same spot at the bottom.
        #expect(try await hue(108, 28, at: 0.5) == .blue)
        #expect(try await hue(108, 28, at: 1.5) == .green)
        #expect(try await hue(82, 2, at: 0.5) == .red)
        #expect(try await hue(108, 90, at: 0.5) == .red)
        #expect(try await hue(108, 28, at: 2.5) == .red)
    }

    /// The colours of the recording are the reason why people compare it with the real thing.
    @Test func whatIsNotCoveredKeepsItsColour() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([CGColor(srgbRed: 0.35, green: 0.5, blue: 0.7, alpha: 1)], to: movie)
        let output = folder.url.appending(path: "output.mp4")
        try await MovieFile.addOverlays(to: movie, scale: 1, framesPerSecond: 10, output: output)
        let before = try #require(try await PixelBuffer(MovieFile.frame(movie, at: 0.5))).color(80, 60)
        let after = try #require(try await PixelBuffer(MovieFile.frame(output, at: 0.5))).color(80, 60)
        for channel in 0 ..< 3 { #expect(abs(Int(before[channel]) - Int(after[channel])) <= 3) }
    }
}
