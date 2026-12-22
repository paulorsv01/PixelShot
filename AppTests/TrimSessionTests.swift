import Foundation
import PixelKit
import Testing
@testable import PixelShot

@MainActor struct TrimSessionTests {
    private let movie = URL(filePath: "/original.mp4")

    private func session(duration: TimeInterval = 10, trim: ClosedRange<TimeInterval>? = nil, copy: @escaping (URL) -> Void = { _ in }) -> TrimSession {
        let record = ShotRecord(
            createdAt: .now, kind: .recording, pixelWidth: 100, pixelHeight: 80, scale: 1, duration: duration, trim: trim
        )
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        return TrimSession(
            record: record, movie: movie, preferences: Preferences(defaults: defaults),
            actions: .init(copy: copy, save: { _ in }, keep: { _, _, _ in }, finish: {})
        )
    }

    @Test func `The ends stay inside the recording and never cross`() {
        let session = session()
        session.setEnd(4)
        session.setStart(9)
        #expect(session.range == 4 - TrimSession.shortest ... 4)
        session.setStart(-3)
        session.setEnd(20)
        #expect(session.range == 0 ... 10)
        #expect(session.isWhole)
    }

    @Test func `A recording shorter than the shortest trim stays whole`() {
        let session = session(duration: 0.1)
        session.setStart(0.05)
        session.setEnd(0.05)
        #expect(session.range == 0 ... 0.1)
    }

    @Test func `Opening a trimmed recording changes nothing, and using everything again does`() {
        let session = session(trim: 2 ... 5)
        #expect(session.range == 2 ... 5)
        #expect(!session.hasChanges)
        session.reset()
        #expect(session.hasChanges)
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
