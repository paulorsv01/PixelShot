import Foundation
import PixelKit
import Testing
@testable import PixelShot

@MainActor struct MovieSessionTests {
    private let movie = URL(filePath: "/original.mp4")

    private func session(duration: TimeInterval = 10, edit: MovieEdit? = nil, copy: @escaping (URL) -> Void = { _ in }) -> MovieSession {
        let record = ShotRecord(
            createdAt: .now, kind: .recording, pixelWidth: 100, pixelHeight: 80, scale: 1, duration: duration, edit: edit
        )
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        return MovieSession(
            record: record, movie: movie, preferences: Preferences(defaults: defaults),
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
