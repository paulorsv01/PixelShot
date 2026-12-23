import CoreGraphics
import Foundation
import PixelKit
import Testing
@testable import PixelShot

@MainActor struct MovieSessionTests {
    private let movie = URL(filePath: "/original.mp4")

    private func session(duration: TimeInterval = 10, edit: MovieEdit? = nil, pointer: PointerTrack? = nil, copy: @escaping (URL) -> Void = { _ in }) -> MovieSession {
        let record = ShotRecord(
            createdAt: .now, kind: .recording, pixelWidth: 100, pixelHeight: 80, scale: 1, duration: duration, edit: edit
        )
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        return MovieSession(
            record: record, movie: movie, pointer: pointer, preferences: Preferences(defaults: defaults),
            actions: .init(copy: copy, save: { _ in }, keep: { _ in }, saveSubtitles: { _ in }, finish: {})
        )
    }

    @Test func `Opening an edited recording changes nothing, and using everything again does`() {
        let session = session(edit: MovieEdit(keeping: 2 ... 5))
        #expect(session.position == 2)
        #expect(!session.hasChanges && !session.isWhole)
        session.reset()
        #expect(session.hasChanges && session.isWhole)
    }

    @Test func `A drag is undone at once and not step by step`() {
        let session = session()
        for moment in [1.0, 2, 3] { session.moveStart(of: 0, to: moment) }
        session.endDrag()
        #expect(session.edit.start == 3)
        session.undo()
        #expect(session.edit.start == 0 && !session.canUndo && !session.hasChanges)
        session.redo()
        #expect(session.edit.start == 3)
    }

    @Test func `Taking out the clip on the screen goes on to what is next to it`() {
        let session = session()
        session.scrub(to: 4)
        session.split()
        session.scrub(to: 6)
        session.split()
        session.scrub(to: 5)
        session.removeClip()
        #expect(session.edit.gaps == [4 ... 6])
        #expect(session.edit.clip(at: session.position) != nil)
        session.scrub(to: 4)
        session.step(by: 1)
        #expect(session.position > 6 && session.position < 6.1)
    }

    @Test func `A cut alone is no change, since it plays the same`() {
        let session = session()
        session.scrub(to: 5)
        session.split()
        #expect(session.edit.clips.count == 2 && !session.hasChanges)
        session.speed = 2
        #expect(session.edit.clips.map(\.speed) == [1, 2] && session.hasChanges)
    }

    @Test func `A crop starts as large as its ratio allows and the whole picture is no crop`() {
        let session = session()
        session.tool = .crop
        session.setCropRatio(.square)
        #expect(session.edit.look.crop == PixelRect(x: 10, y: 0, width: 80, height: 80))
        #expect(session.shownSize == CGSize(width: 100, height: 80) && session.finishedSize == CGSize(width: 80, height: 80))
        session.togglePlay()
        #expect(session.tool == nil && session.shownSize == CGSize(width: 80, height: 80))
        session.previewCrop(session.bounds)
        session.endDrag()
        #expect(session.edit.look.crop == nil && !session.hasChanges)
    }

    @Test(.timeLimit(.minutes(1))) func `What was said becomes captions that can be corrected and undone`() async {
        let record = ShotRecord(createdAt: .now, kind: .recording, pixelWidth: 100, pixelHeight: 80, scale: 1, duration: 10)
        var asked: [String] = []
        var subtitles = ""
        let session = MovieSession(
            record: record, movie: movie, preferences: Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!),
            listen: { _, language in
                asked.append(language.identifier(.bcp47))
                return asked.count == 1 ? [] : [.init("Pixel", start: 1, end: 2), .init(" Soft", start: 2, end: 3)]
            }, actions: .init(copy: { _ in }, save: { _ in }, keep: { _ in }, saveSubtitles: { subtitles = $0 }, finish: {})
        )
        session.captionLanguage = "pt-BR"
        session.writeCaptions()
        while session.isListening { await Task.yield() }
        #expect(session.heardNothing && !session.canUndo)
        session.writeCaptions()
        while session.isListening { await Task.yield() }
        #expect(asked == ["pt-BR", "pt-BR"] && !session.heardNothing)
        #expect(session.caption == nil)
        session.scrub(to: 1.5)
        for text in ["PixelS", "PixelShot"] { session.previewCaption(text) }
        session.endDrag()
        #expect(session.caption?.text == "PixelShot" && session.hasChanges)
        session.saveSubtitles()
        #expect(subtitles == "1\n00:00:01,000 --> 00:00:03,000\nPixelShot\n\n")
        session.undo()
        #expect(session.caption?.text == "Pixel Soft")
        session.undo()
        #expect(session.edit.look.captions.isEmpty && !session.canUndo)
    }

    @Test func `Every click gets a zoom, and the one that is changed is the one that was chosen`() throws {
        var pointer = PointerTrack()
        for time in [2.0, 8] { pointer.note(CGPoint(x: 0.5, y: 0.5), clicked: true, at: time) }
        let session = session(pointer: pointer)
        session.zoomOnClicks()
        #expect(session.edit.look.zooms.count == 2 && session.zoom == nil)
        session.select(session.edit.look.zooms[1])
        #expect(session.position > 7 && session.shownSize == CGSize(width: 100, height: 80))
        session.previewZoomArea(PixelRect(x: 60, y: 0, width: 25, height: 20))
        session.endDrag()
        #expect(session.zoom?.scale == 4 && session.zoom?.center == CGPoint(x: 72.5, y: 10))
        #expect(session.edit.look.zooms[0].center == nil)
        session.setZoomFollowsPointer(true)
        #expect(session.zoom?.center == nil)
        session.removeZoom()
        #expect(session.edit.look.zooms.count == 1 && session.tool == nil)
    }

    @Test func `Opening a zoom takes the one that is there before it makes another`() {
        let session = session()
        session.scrub(to: 2)
        session.openZoom()
        let zoom = session.zoom
        #expect(zoom?.start == 2)
        session.tool = nil
        session.scrub(to: 3)
        session.openZoom()
        #expect(session.zoom == zoom && session.edit.look.zooms.count == 1)
        session.undo()
        #expect(session.edit.look.zooms.isEmpty && session.tool == nil)
    }

    @Test func `A zoom is held by an edge or as a whole, and doesn't jump to the pointer`() throws {
        let session = session()
        session.scrub(to: 2)
        session.openZoom()
        let zooms = session.edit.look.zooms.map(TimeLane.Span.init)
        let scale = TimelineScale(width: 1028, inset: 14, duration: 10)
        #expect(TimeLane.Hold(at: 100, of: zooms, scale: scale) == nil)
        for (x, part, moment) in [(216.0, TimeLane.Hold.Part.start, 3.0), (350, .whole, 3), (512, .end, 6)] {
            let hold = try #require(TimeLane.Hold(at: x, of: zooms, scale: scale))
            #expect(hold.part == part)
            #expect(abs(hold.moment(movedBy: 100, scale: scale) - moment) < 0.001)
        }
    }

    @Test func `Drawing next to a redaction makes another one, and drawing it goes back at once`() throws {
        let session = session()
        session.tool = .cover(nil)
        for width in [20, 30] { session.previewCover(PixelRect(x: 0, y: 0, width: width, height: 20)) }
        session.endDrag()
        let first = try #require(session.cover)
        #expect(session.edit.look.covers.count == 1 && first.area.width == 30 && session.otherCovers.isEmpty)
        session.tool = .cover(nil)
        session.previewCover(PixelRect(x: 50, y: 50, width: 20, height: 20))
        session.endDrag()
        #expect(session.edit.look.covers.count == 2 && session.otherCovers == [first] && session.redacts)
        session.undo()
        #expect(session.edit.look.covers == [first] && session.cover == nil && session.isCovering)
    }

    /// Without the second file, what is under it would still be in the history.
    @Test(arguments: [false, true]) func `Being done takes what was redacted out of the original too`(isCut: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = folder.appending(path: "movie.mp4")
        try await PlainMovie.write(width: 160, height: 120, to: movie)
        var kept: MovieSession.Kept?
        let session = MovieSession(
            record: ShotRecord(createdAt: .now, kind: .recording, pixelWidth: 160, pixelHeight: 120, scale: 1, duration: 2), movie: movie,
            preferences: Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!),
            actions: .init(copy: { _ in }, save: { _ in }, keep: { kept = $0 }, saveSubtitles: { _ in }, finish: {})
        )
        defer { session.close() }
        session.tool = .cover(nil)
        session.redactionLook = .solid
        session.previewCover(PixelRect(x: 40, y: 40, width: 40, height: 40))
        session.endDrag()
        if isCut { session.moveStart(of: 0, to: 1) }
        try await session.commit()

        let result = try #require(kept)
        #expect((result.edit == nil) == !isCut && (result.movie == nil) == !isCut)
        #expect(result.edit?.look.covers.isEmpty != false)
        let files = try [#require(result.redacted)] + (isCut ? [#require(result.movie)] : [])
        for file in files {
            for time in [0, 0.9] {
                let picture = try await MovieFile.frame(file, at: time)
                #expect(try brightness(of: picture, x: 60, y: 60) < 40)
                #expect(try brightness(of: picture, x: 20, y: 20) > 200)
            }
        }
        #expect(try await MovieFile.details(files[0]).duration == 2)
    }

    private func brightness(of picture: CGImage, x: Int, y: Int) throws -> UInt8 {
        var pixel: UInt8 = 0
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )
        try context?.draw(#require(picture.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        context?.flush()
        return pixel
    }

    @Test func `A whole movie goes out as the original file`() async {
        let copied = await withCheckedContinuation { continuation in
            session { continuation.resume(returning: $0) }.copy()
        }
        #expect(copied == movie)
    }

    @Test func `Every pixel of the timeline maps to the moment under it`() {
        let scale = TimelineScale(width: 228, inset: 14, duration: 20)
        #expect(scale.x(0) == 14)
        #expect(scale.x(20) == 214)
        #expect(scale.seconds(114) == 10)
        #expect(scale.seconds(0) == 0)
        #expect(scale.seconds(500) == 20)
    }
}
