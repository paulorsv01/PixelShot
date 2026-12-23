import AppKit
import PixelKit
import Testing
@testable import PixelShot

@MainActor struct CameraBubbleTests {
    private final class FakeFeed: CameraFeed {
        let layer = CALayer()
        var isMirrored = false
        var onLoss: (() -> Void)?
        var calls: [String] = []
        func start() async throws {}
        func stop() { calls.append("stop") }
        func record(to _: URL) async throws { calls.append("record") }
        func pauseMovie() { calls.append("pause") }
        func resumeMovie() { calls.append("resume") }
        func finishMovie() async { calls.append("finish") }
    }

    private let area = CGRect(x: 100, y: 200, width: 1000, height: 600)
    private let feed = FakeFeed()

    private func bubble(_ look: CameraLook = CameraLook()) -> CameraBubble { CameraBubble(feed, look: look, over: area) }

    @Test func `It starts in the lower right corner and can't be dragged out of the recording`() {
        let bubble = bubble()
        #expect(bubble.screenFrame.midX > area.midX && bubble.screenFrame.midY < area.midY)
        bubble.drag(to: CGPoint(x: -4000, y: 4000))
        #expect(area.contains(bubble.screenFrame))
        #expect(bubble.screenFrame.midX < area.midX && bubble.screenFrame.midY > area.midY)
        bubble.drag(to: CGPoint(x: 400, y: 450))
        #expect(abs(bubble.screenFrame.minX - 400) < 0.01 && abs(bubble.screenFrame.minY - 450) < 0.01)
    }

    @Test func `Filling the recording and going back leaves it where it was`() {
        let bubble = bubble()
        let before = bubble.screenFrame
        bubble.toggleFill()
        #expect(bubble.screenFrame == area)
        bubble.toggleFill()
        #expect(bubble.screenFrame == before)
    }

    /// A window can't see the bubble, so what happens on the screen has to be told to the movie.
    @Test func `A recorded window learns where the camera was and when it was hidden`() async throws {
        let bubble = bubble()
        var now: TimeInterval = 0
        try await bubble.record(in: .temporaryDirectory)
        bubble.start { now }
        now = 2
        bubble.drag(to: CGPoint(x: -4000, y: 4000))
        now = 4
        bubble.toggleShown()
        let movie = try #require(await bubble.finishedMovie())
        func placement(_ time: TimeInterval) throws -> CameraTrack.Placement { try #require(movie.track.placement(at: time)) }
        #expect(try placement(1).frame.midX > 0.5 && placement(1).frame.midY > 0.5)
        #expect(try placement(3).frame.midX < 0.5 && placement(3).frame.midY < 0.5)
        #expect(try placement(3).opacity == 1)
        #expect(try placement(5).opacity == 0)
    }

    @Test func `Pausing also stops its movie, and an area needs none`() async throws {
        let bubble = bubble()
        bubble.pause()
        bubble.resume()
        #expect(feed.calls.isEmpty)
        #expect(await bubble.finishedMovie() == nil)
        try await bubble.record(in: .temporaryDirectory)
        bubble.pause()
        bubble.resume()
        #expect(feed.calls == ["record", "pause", "resume"])
    }

    @Test func `A camera that was unplugged disappears and can't be brought back`() {
        let bubble = bubble()
        var isTold = false
        bubble.onLoss = { isTold = true }
        feed.onLoss?()
        #expect(isTold)
        #expect(!bubble.isShown && !bubble.isConnected)
    }

    @Test func `What is chosen in the menu is kept for the next recording`() throws {
        let bubble = bubble()
        var kept: CameraLook?
        bubble.onChange = { kept = $0 }
        let mirror = try #require(bubble.menu().items.last)
        #expect(mirror.state == .on)
        _ = mirror.target?.perform(mirror.action)
        #expect(kept?.isMirrored == false)
        #expect(!feed.isMirrored)
    }
}
