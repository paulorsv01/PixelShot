import CoreGraphics
import Foundation
import Testing
@testable import PixelKit

struct KeyTrackTests {
    private func track(_ presses: [(KeyTrack.Press, TimeInterval)]) -> KeyTrack {
        var track = KeyTrack()
        for (press, time) in presses { track.press(press, at: time) }
        return track
    }

    @Test func aLabelStaysLongEnoughToBeReadAndFades() throws {
        let track = track([(.keys(["⌘", "C"]), 1)])
        #expect(track.label(at: 0.9) == nil)
        #expect(try #require(track.label(at: 2)).label.caps == ["⌘", "C"])
        #expect(try #require(track.label(at: 2)).opacity == 1)
        #expect(try #require(track.label(at: 2.5)).opacity < 1)
        #expect(track.label(at: 2.7) == nil)
    }

    @Test func theSameKeysAreCounted() {
        let track = track([(.keys(["⌘", "Z"]), 1), (.keys(["⌘", "Z"]), 1.4), (.keys(["⌘", "Z"]), 2), (.keys(["⌘", "Z"]), 9)])
        #expect(track.label(at: 1.2)?.label.count == 1)
        #expect(track.label(at: 2.1)?.label.count == 3)
        // So much later that it is something else.
        #expect(track.label(at: 9.1)?.label.count == 1)
    }

    /// A box for each letter would flicker, and nobody could read the word.
    @Test func lettersBecomeWords() {
        let track = track([(.text("h"), 1), (.text("e"), 1.2), (.text("o"), 1.4), (.erase, 1.6), (.text("y"), 1.8), (.keys(["↩"]), 2)])
        #expect(track.label(at: 1.1)?.label.caps == ["h"])
        #expect(track.label(at: 1.5)?.label.caps == ["heo"])
        #expect(track.label(at: 1.9)?.label.caps == ["hey"])
        #expect(track.label(at: 2.1)?.label.caps == ["↩"])
    }

    @Test func onlyTheEndOfALongTextIsShown() {
        var track = KeyTrack()
        for (index, letter) in String(repeating: "abcdefghij", count: 5).enumerated() { track.press(.text(String(letter)), at: Double(index) * 0.1) }
        #expect(track.label(at: 5)?.label.caps.first?.count == 28)
        #expect(track.label(at: 5)?.label.caps.first?.hasSuffix("hij") == true)
    }

    @Test func erasingEverythingAndSpacesAloneShowNothing() {
        #expect(track([(.text("a"), 1), (.erase, 1.2)]).label(at: 1.3) == nil)
        #expect(track([(.text(" "), 1)]).isEmpty)
        #expect(track([(.erase, 1)]).label(at: 1.1)?.label.caps == ["⌫"])
    }

    /// A window is recorded without what floats over it, so its keys only exist if they are written into the file.
    @Test func keysAreWrittenIntoAMovie() async throws {
        let folder = try TemporaryFolder.created()
        let movie = folder.url.appending(path: "movie.mp4")
        try await SyntheticMovie.write([SyntheticMovie.red, SyntheticMovie.green, .blue], to: movie)
        let output = folder.url.appending(path: "keys.mp4")
        try await MovieFile.addOverlays(keys: track([(.keys(["⌘", "C"]), 0.5)]), to: movie, scale: 1, framesPerSecond: 30, output: output)
        #expect(try await abs(MovieFile.details(output).duration - 3) < 0.1)
        // The label is dark and in the middle of the lower end.
        func brightness(at seconds: Double) async throws -> Double {
            let buffer = try #require(try await PixelBuffer(MovieFile.frame(output, at: seconds)))
            return try #require(buffer.brightness(x: buffer.width / 2, y: buffer.height - 18))
        }
        let original = try await brightness(at: 0.2)
        #expect(try await brightness(at: 0.8) < original * 0.7)
        #expect(try await Hue(MovieFile.frame(output, at: 0.2)) == .red)
        #expect(try await Hue(MovieFile.frame(output, at: 2.8)) == .blue)
    }
}
