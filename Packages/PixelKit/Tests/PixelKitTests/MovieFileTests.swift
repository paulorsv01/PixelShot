import AVFoundation
import Foundation
import Testing
@testable import PixelKit

struct MovieFileTests {
    @Test func aMovieFromSomewhereElseBecomesAnMP4() async throws {
        let folder = try TemporaryFolder.created()
        let source = folder.url.appending(path: "source.mov")
        try await SyntheticMovie.write([SyntheticMovie.red, SyntheticMovie.green], to: source)
        let output = folder.url.appending(path: "movie.mp4")
        try await MovieFile.bring(in: source, to: output)
        #expect(try await abs(MovieFile.details(output).duration - 2) < 0.15)
        #expect(try Data(contentsOf: output).dropFirst(4).prefix(4) == Data("ftyp".utf8))
        await #expect(throws: (any Error).self) {
            try Data("no movie".utf8).write(to: source)
            try await MovieFile.bring(in: source, to: output)
        }
    }

    @Test func partsAreJoinedInOrderWithoutAGap() async throws {
        let folder = try TemporaryFolder.created()
        let parts = [folder.url.appending(path: "0.mp4"), folder.url.appending(path: "1.mp4")]
        try await SyntheticMovie.write([SyntheticMovie.red], to: parts[0])
        try await SyntheticMovie.write([SyntheticMovie.green, .blue], to: parts[1])
        let joined = folder.url.appending(path: "joined.mp4")
        try await MovieFile.join(parts, to: joined)
        let details = try await MovieFile.details(joined)
        #expect(abs(details.duration - 3) < 0.05)
        #expect(details.width == 160 && details.height == 120)
        for (second, expected) in [(0.9, Hue.red), (1.1, .green), (2.5, .blue)] {
            #expect(try await Hue(MovieFile.frame(joined, at: second)) == expected, "at \(second) s")
        }
    }

    /// Players that only play the first track would drop the microphone.
    @Test func systemAudioAndMicrophoneEndUpInOneTrack() async throws {
        let folder = try TemporaryFolder.created()
        let part = folder.url.appending(path: "0.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, .blue], audioTracks: 2, to: part)
        #expect(try await MovieFile.audioTrackCount(part) == 2)
        let joined = folder.url.appending(path: "joined.mp4")
        try await MovieFile.join([part], to: joined)
        #expect(try await MovieFile.audioTrackCount(joined) == 1)
        #expect(try await Hue(MovieFile.frame(joined, at: 1.5)) == .blue)
    }

    /// The cut falls between key frames, which is where copying the compressed frames would keep the red ones.
    @Test func trimmingRemovesWhatWasCutFromTheFile() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, SyntheticMovie.green, .blue], to: movie)
        let trimmed = folder.url.appending(path: "trimmed.mp4")
        try await MovieFile.write(FinishedMovie(movie, edit: MovieEdit(keeping: 1.2 ... 2.6)), to: trimmed)
        #expect(try await abs(MovieFile.details(trimmed).duration - 1.4) < 0.11)
        #expect(try await Hue(MovieFile.frame(trimmed)) == .green)
        #expect(try await Hue(MovieFile.frame(trimmed, at: 1.2)) == .blue)
        #expect(try await MovieFile.storedFrameCount(trimmed) <= 15)
    }

    /// macOS shrinks what is too large for H.264 without an error, and the areas of an edit would be somewhere else after it.
    @Test func aLargeRecordingKeepsItsSizeUnlessItIsAskedToBeSmaller() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4"), output = folder.url.appending(path: "output.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red], audioTracks: 2, to: movie, width: 4800, height: 240)
        let edited = FinishedMovie(movie, edit: MovieEdit(keeping: 0 ... 0.5))
        for (maxPixels, width, height) in [(nil, 4800, 240), (1280, 1280, 64), (9000, 4800, 240)] as [(Int?, Int, Int)] {
            try await MovieFile.write(edited, maxPixels: maxPixels, to: output)
            let details = try await MovieFile.details(output)
            #expect(details.width == width && details.height == height)
        }
        try await MovieFile.join([movie], to: output)
        #expect(try await MovieFile.details(output).width == 4800)
    }

    @Test func aMovieGoesOutWithoutItsMiddleAndAsFastAsItWasTold() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, SyntheticMovie.green, .blue, SyntheticMovie.red], audioTracks: 1, to: movie)
        var edit = MovieEdit(duration: 4)
        edit.split(at: 1)
        edit.split(at: 2)
        edit.remove(1)
        edit.setSpeed(2, of: 1)
        let output = folder.url.appending(path: "output.mp4")
        try await MovieFile.write(FinishedMovie(movie, edit: edit), to: output)
        #expect(try await abs(MovieFile.details(output).duration - 2) < 0.1)
        #expect(try await MovieFile.audioTrackCount(output) == 1)
        for (second, expected) in [(0.5, Hue.red), (1.2, .blue), (1.8, .red)] {
            #expect(try await Hue(MovieFile.frame(output, at: second)) == expected, "at \(second) s")
        }
        #expect(try await MovieFile.storedFrameCount(output) <= 122)

        edit.isMuted = true
        try await MovieFile.write(FinishedMovie(movie, edit: edit), to: output)
        #expect(try await MovieFile.audioTrackCount(output) == 0)
    }
}

private extension MovieFile {
    /// Counts what is in the file, including frames that a player would skip.
    static func storedFrameCount(_ url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let cursor = try #require(track.makeSampleCursorAtFirstSampleInDecodeOrder())
        return 1 + Int(cursor.stepInDecodeOrder(byCount: 100_000))
    }
}
