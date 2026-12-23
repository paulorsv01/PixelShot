import AppKit
import PixelKit
import SwiftUI
import Testing
@testable import PixelShot

@MainActor final class StageCameraTests {
    private let preferences = Preferences(defaults: UserDefaults(suiteName: "StageCameraTests-\(UUID())")!)
    private let display = Screens.display()
    private let model: StageModel
    private let stage: StageView
    private let window: NSWindow
    private let camera: StageCamera
    private let made = Made()

    private final class Made {
        var feeds: [FakeFeed] = []
        var bubbles: [CameraBubble] = []
        var delay = Duration.zero
    }

    private var feeds: [FakeFeed] { made.feeds }
    private var bubbles: [CameraBubble] { made.bubbles }

    init() {
        StageModel.lastRecordedAreas = [:]
        model = StageModel(displays: [display], mode: .area, medium: .video)
        stage = StageView(display: display, model: model, preferences: preferences)
        window = NSWindow(contentRect: display.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = stage
        window.orderBack(nil)
        camera = StageCamera(model: model, preferences: preferences) { [made] _, area in
            let feed = FakeFeed(), bubble = CameraBubble(feed, look: CameraLook(), over: area)
            feed.delay = made.delay
            made.feeds.append(feed)
            made.bubbles.append(bubble)
            return bubble
        } view: { [stage] _ in stage }
    }

    isolated deinit {
        camera.close()
        window.close()
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(120)) }

    /// A machine with a lot to do takes its time to show the camera.
    private func appears() async throws -> CameraBubbleView {
        for _ in 0 ..< 250 where picture == nil { try await Task.sleep(for: .milliseconds(20)) }
        return try #require(picture)
    }

    private func drag(from start: (Int, Int), to end: (Int, Int)) {
        model.pointerDown(at: CGPoint(x: start.0, y: start.1), on: 1, modifiers: [])
        model.pointerDragged(to: CGPoint(x: end.0, y: end.1), modifiers: [])
        model.pointerUp(modifiers: [])
    }

    private var picture: CameraBubbleView? { stage.subviews.lazy.compactMap { $0 as? CameraBubbleView }.first }

    /// People want to see themselves before the recording, in the place where it will have them.
    @Test func `The camera shows up as soon as there is something to record`() async throws {
        preferences.recording.cameraID = "camera"
        try await settle()
        #expect(feeds.isEmpty)
        drag(from: (50, 40), to: (350, 240))
        let first = try await appears()
        #expect(feeds.count == 1)
        #expect(CGRect(x: 50, y: 40, width: 300, height: 200).contains(first.frame))
        // Under the controls, or it would hide the button that starts the recording.
        #expect(try #require(stage.subviews.firstIndex(of: first)) < stage.subviews.count - 1)

        drag(from: (200, 100), to: (170, 80))
        try await settle()
        #expect(CGRect(x: 20, y: 20, width: 300, height: 200).contains(first.frame))
        #expect(feeds.count == 1)
    }

    @Test func `A window that was clicked shows it too`() async throws {
        preferences.recording.cameraID = "camera"
        model.select(.window)
        drag(from: (150, 100), to: (150, 100))
        #expect(Screens.front.frame.cgRect.contains(try await appears().frame))
    }

    @Test func `Turning it off, or going back to pictures, turns off the camera`() async throws {
        preferences.recording.cameraID = "camera"
        drag(from: (50, 40), to: (350, 240))
        _ = try await appears()
        preferences.recording.cameraID = nil
        try await settle()
        #expect(feeds.map(\.calls) == [["stop"]] && picture == nil)
        preferences.recording.cameraID = "another"
        _ = try await appears()
        #expect(feeds.count == 2)
        model.select(.photo)
        try await settle()
        #expect(feeds.last?.calls == ["stop"] && picture == nil)
    }

    /// Turning the camera off and on again would take a second in which the recording has a hole.
    @Test func `The recording goes on with the same camera`() async throws {
        preferences.recording.cameraID = "camera"
        drag(from: (50, 40), to: (350, 240))
        _ = try await appears()
        let place = bubbles[0].screenFrame
        camera.leaveStage()
        #expect(picture == nil)
        let kept: CameraBubble? = await camera.take()
        let taken: CameraBubble = try #require(kept)
        #expect(taken === bubbles[0])
        #expect(taken.screenFrame == place)
        #expect(feeds[0].calls.isEmpty)
        taken.close()
        #expect(feeds[0].calls == ["stop"])
    }

    @Test func `A camera that isn't ready when the recording starts is waited for`() async throws {
        made.delay = .milliseconds(400)
        preferences.recording.cameraID = "camera"
        drag(from: (50, 40), to: (350, 240))
        try await settle()
        #expect(feeds.count == 1 && picture == nil)
        camera.leaveStage()
        let taken: CameraBubble? = await camera.take()
        #expect(taken === bubbles[0] && feeds[0].calls.isEmpty)
        taken?.close()
    }

    @Test func `A camera that isn't ready when the stage closes goes off again`() async throws {
        made.delay = .milliseconds(200)
        preferences.recording.cameraID = "camera"
        drag(from: (50, 40), to: (350, 240))
        try await settle()
        camera.close()
        try await Task.sleep(for: .milliseconds(300))
        #expect(feeds.map(\.calls) == [["stop"]])
    }

    /// An option that macOS refuses must not look as if it was on.
    @Test func `An option only turns on once macOS agreed`() async throws {
        var asked: [RecordingAccess] = [], agrees = false
        let camera = Binding { [preferences] in preferences.recording.cameraID } set: { [preferences] in preferences.recording.cameraID = $0 }
            .asking(for: .camera) { access in
                asked.append(access)
                return agrees
            }
        camera.wrappedValue = "camera"
        try await settle()
        #expect(asked == [.camera] && preferences.recording.cameraID == nil)
        agrees = true
        camera.wrappedValue = "camera"
        try await settle()
        #expect(preferences.recording.cameraID == "camera")
        camera.wrappedValue = "another"
        #expect(preferences.recording.cameraID == "another")
        camera.wrappedValue = nil
        #expect(preferences.recording.cameraID == nil && asked.count == 2)
    }
}
