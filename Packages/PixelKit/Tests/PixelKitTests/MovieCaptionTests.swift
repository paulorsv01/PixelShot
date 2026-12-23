import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import PixelKit

struct MovieCaptionTests {
    /// Each word lasts for as long as it has letters, a tenth of a second for each, right after the one before it.
    private func words(_ text: String, from start: TimeInterval = 0) -> [SpeechReader.Word] {
        var time = start
        return text.split(separator: " ").enumerated().map { index, word in
            defer { time += Double(word.count) / 10 }
            return SpeechReader.Word((index == 0 ? "" : " ") + word, start: time, end: time + Double(word.count) / 10)
        }
    }

    @Test func aPauseStartsAnotherCaption() {
        let captions = MovieCaption.captions(of: words("Open the settings") + words("Choose a color", from: 5))
        #expect(captions.map(\.text) == ["Open the settings", "Choose a color"])
        #expect(captions.map(\.start) == [0, 5])
        #expect(abs(captions[0].end - 1.5) < 0.001)
    }

    /// More than two lines cover the picture, and nobody can read them in time.
    @Test func whoeverTalksWithoutStoppingGetsShortCaptions() {
        let captions = MovieCaption.captions(of: words(String(repeating: "something important ", count: 20)))
        #expect(captions.count > 4)
        #expect(captions.allSatisfy { $0.text.count <= 72 })
        // Without gaps between them, which would flicker.
        #expect(zip(captions, captions.dropFirst()).allSatisfy { $0.end == $1.start })
    }

    /// Transcribers write languages without spaces as they are.
    @Test func wordsAreJoinedAsTheyAreWritten() {
        let captions = MovieCaption.captions(of: [.init("設定を", start: 0, end: 0.5), .init("開く。", start: 0.5, end: 1)])
        #expect(captions.map(\.text) == ["設定を開く。"])
    }

    private func edit(_ captions: [(String, ClosedRange<TimeInterval>)], duration: TimeInterval = 20) -> MovieEdit {
        var edit = MovieEdit(duration: duration)
        edit.look.setCaptions(captions.map { MovieCaption($0, start: $1.lowerBound, end: $1.upperBound) })
        return edit
    }

    /// A file of subtitles goes with the finished movie, where nothing is at the time at which it was recorded.
    @Test func subtitlesFollowCutsAndSpeeds() {
        var edit = edit([("One", 1 ... 3), ("Gone", 5 ... 6), ("Two", 7 ... 9), ("", 12 ... 13)])
        edit.split(at: 2)
        edit.split(at: 8)
        edit.remove(1)
        edit.setSpeed(2, of: 1)
        #expect(edit.subtitles == """
        1
        00:00:01,000 --> 00:00:02,000
        One

        2
        00:00:02,000 --> 00:00:02,500
        Two


        """)
    }

    @Test func cuttingThePausesLeavesABreathAndTheWords() {
        var edit = edit([("One", 1 ... 3), ("Two", 3.5 ... 5), ("Three", 9 ... 10)])
        #expect(edit.hasPauses)
        edit.cutPauses()
        #expect(edit.gaps == [5.25 ... 8.75] && !edit.hasPauses)
        // The beginning and the end can show something without words.
        #expect(edit.start == 0 && edit.end == 20)
    }

    @Test func aCaptionStopsAtItsNeighbors() throws {
        var look = edit([("One", 1 ... 3), ("Two", 4 ... 6), ("Three", 8 ... 9)]).look
        let id = look.captions[1].id
        look.startCaption(id, at: 0)
        look.endCaption(id, at: 20, duration: 20)
        #expect(look.captions[1].start == 3 && look.captions[1].end == 8)
        look.endCaption(id, at: 5, duration: 20)
        look.moveCaption(id, to: 19, duration: 20)
        #expect(look.captions[1].start == 6 && look.captions[1].end == 8)
        look.addCaption("Between", at: 4, duration: 20)
        #expect(look.captions.map(\.text) == ["One", "Between", "Two", "Three"])
        #expect(look.captions[1].start == 4 && look.captions[1].end == 6)
        #expect(!look.canAddCaption(at: 7, duration: 20))
        look.addCaption("Last", at: 20, duration: 20)
        #expect(look.captions.last?.start == 19 && look.captions.last?.end == 20)
        #expect(try JSONDecoder().decode(MovieLook.self, from: JSONEncoder().encode(look)) == look)
    }

    @Test func aCaptionIsOnThePictureOnlyWhileItIsSaid() throws {
        let canvas = Canvas(width: 400, height: 200)
        var look = edit([("Words", 1 ... 3)]).look
        func dark(at moment: TimeInterval, _ y: Int) throws -> Bool {
            let frame = MovieFrame(look, width: 400, height: 200, scale: 1, poster: canvas.image)
            let picture = frame.paint(CIImage(cgImage: canvas.image), camera: nil, at: moment)
            let image = try #require(CIContext().createCGImage(picture, from: CGRect(x: 0, y: 0, width: 400, height: 200)))
            return try #require(PixelBuffer(image)).color(200, y)[0] < 200
        }
        #expect(try dark(at: 2, 187))
        #expect(try !dark(at: 0.5, 187) && !dark(at: 3, 187) && !dark(at: 2, 13))
        look.hasCaptionsOnTop = true
        #expect(try dark(at: 2, 13) && !dark(at: 2, 187))
        look.showsCaptions = false
        #expect(try !dark(at: 2, 13))
    }
}
