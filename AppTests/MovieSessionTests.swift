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
            actions: .init(copy: copy, save: { _ in }, keep: { _, _, _, _ in }, finish: {})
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
        let zooms = session.edit.look.zooms
        let scale = TimelineScale(width: 1028, inset: 14, duration: 10)
        #expect(ZoomLane.Hold(at: 100, of: zooms, scale: scale) == nil)
        for (x, part, moment) in [(216.0, ZoomLane.Hold.Part.start, 3.0), (350, .whole, 3), (512, .end, 6)] {
            let hold = try #require(ZoomLane.Hold(at: x, of: zooms, scale: scale))
            #expect(hold.part == part)
            #expect(abs(hold.moment(movedBy: 100, scale: scale) - moment) < 0.001)
        }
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
