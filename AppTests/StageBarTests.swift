import AppKit
import SwiftUI
import Testing
@testable import PixelShot

@MainActor
struct StageBarTests {
    /// The controls that go away with the options once sent the search for the next one to focus into a loop, with the
    /// frozen screen covering everything. A regression shows up as a test that never ends.
    @Test(arguments: [0, 25]) func theBarChangesWhileItIsOnTheScreen(pause: Int) async throws {
        let display = Screens.display()
        let preferences = Preferences(defaults: UserDefaults(suiteName: "StageBarTests")!)
        let model = StageModel(displays: [display], mode: .area)
        let window = NSWindow(contentRect: display.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = StageView(display: display, model: model, preferences: preferences)
        window.orderBack(nil)
        defer { window.close() }
        await model.prepare()

        for _ in 0 ..< 3 {
            for change in [
                { model.select(.measure) }, { model.select(.video) }, { model.isShowingOptions = true }, { model.select(.photo) },
                { model.isShowingOptions = true }, { model.select(.measure) }, { model.select(.dp) }, { model.select(.window) },
            ] {
                change()
                try await Task.sleep(for: .milliseconds(pause))
            }
        }
        #expect(model.mode == .window)
    }

    /// The options once made the view of the bar grow upwards under it, so every button jumped up and slid back down.
    /// Now that view is as tall as the screen, and must not take the drags meant for it.
    @Test func theOptionsOpenWithoutMovingTheBar() async throws {
        let (stage, model, window) = try await stage()
        defer { window.close() }
        model.select(.video)

        func bar() async throws -> CGRect {
            try await Task.sleep(for: .milliseconds(600))
            return try #require(stage.subviews.first { $0 is NSHostingView<StageBar> }).frame
        }
        /// What a click gets, with the origin at the top-left corner.
        func isStage(_ x: CGFloat, _ y: CGFloat) -> Bool {
            stage.hitTest(stage.convert(CGPoint(x: x, y: y), to: stage.superview)) === stage
        }

        let closed = try await bar()
        #expect(!isStage(Self.photo.x, Self.photo.y))
        #expect(isStage(600, 150))
        #expect(isStage(600, 600))
        #expect(isStage(1100, 700))

        model.isShowingOptions = true
        #expect(try await bar() == closed)
        #expect(!isStage(Self.photo.x, Self.photo.y))
        #expect(!isStage(600, 600))
        #expect(isStage(600, 150))
        #expect(isStage(1100, 700))
    }

    /// Turning on the sound once made the bar wider and the options taller, so the switch went away from under the pointer
    /// that had just clicked it.
    @Test func nothingMovesWhileOptionsChange() async throws {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "StageBarTests-\(UUID())")!)
        let (stage, model, window) = try await stage(preferences)
        defer { window.close() }
        model.select(.video)
        model.isShowingOptions = true
        let bar = try #require(stage.subviews.lazy.compactMap { $0 as? NSHostingView<StageBar> }.first)
        func places() async throws -> [CGRect] {
            try await Task.sleep(for: .milliseconds(500))
            return [bar.rootView.footprint.groups, bar.rootView.footprint.accessory]
        }

        let before = try await places()
        #expect(before.allSatisfy { !$0.isEmpty })
        let microphone = InputDevice.standard(.microphone)?.id ?? "microphone", camera = InputDevice.standard(.camera)?.id ?? "camera"
        let changes: [(String, () -> Void)] = [
            ("system audio", { preferences.recording.recordsSystemAudio = true }),
            ("microphone", { preferences.recording.microphoneID = microphone }),
            ("camera", { preferences.recording.cameraID = camera }),
            ("keys", { preferences.recording.shownKeys = .all }),
            ("timer", { preferences.delay = 10 }),
            ("shape", { preferences.areaShape.kind = .wide }),
            ("size", { preferences.areaShape.kind = .size }),
            ("window", { model.select(.window) }),
        ]
        for (name, change) in changes {
            change()
            #expect(try await places() == before, "\(name)")
        }
    }

    /// Measuring has the most to choose from, and people who make everything on the screen larger have the least room for it.
    @Test func `The whole bar fits a small display`() async throws {
        let size = CGSize(width: 1024, height: 665)
        let (stage, model, window) = try await stage(size: size)
        defer { window.close() }
        model.select(.measure)
        model.pointerDown(at: CGPoint(x: 100, y: 100), on: 1, modifiers: [])
        model.pointerDragged(to: CGPoint(x: 900, y: 400), modifiers: [])
        model.pointerUp(modifiers: [])
        try await Task.sleep(for: .milliseconds(600))
        #expect(model.measuredBounds != nil)
        let bar = try #require(stage.subviews.lazy.compactMap { $0 as? NSHostingView<StageBar> }.first).rootView.footprint.groups
        #expect(bar.width > StageBar.width)
        #expect(CGRect(origin: .zero, size: size).insetBy(dx: StageBar.margin, dy: 0).contains(bar))
    }

    /// With an area already chosen, moving away from its corner changes nothing but the cursor, which once stayed the
    /// one that resizes.
    @Test func theCursorFollowsThePointer() async throws {
        let (stage, model, window) = try await stage()
        defer { window.close() }
        model.select(.video)
        model.pointerDown(at: CGPoint(x: 100, y: 100), on: 1, modifiers: [])
        model.pointerDragged(to: CGPoint(x: 500, y: 400), modifiers: [])
        model.pointerUp(modifiers: [])

        func cursor(at point: CGPoint) async throws -> NSCursor {
            stage.mouseMoved(with: try #require(NSEvent.mouseEvent(
                with: .mouseMoved, location: stage.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            )))
            try await Task.sleep(for: .milliseconds(100))
            return stage.cursor
        }

        let corner = try await cursor(at: CGPoint(x: 500, y: 400))
        #expect(corner != .crosshair && corner != .arrow)
        #expect(try await cursor(at: CGPoint(x: 900, y: 500)) == .crosshair)
        #expect(try await cursor(at: CGPoint(x: 300, y: 250)) == .openHand)
        #expect(try await cursor(at: Self.photo) == .arrow)
        #expect(try await cursor(at: CGPoint(x: 900, y: 500)) == .crosshair)
    }

    private static let size = CGSize(width: 1200, height: 800)
    /// The first button of the bar, with the origin at the top-left corner.
    private static let photo = CGPoint(x: size.width / 2 - StageBar.width / 2 + 30, y: size.height - 28 - StageBar.margin - 28)

    private func stage(
        _ preferences: Preferences = Preferences(defaults: UserDefaults(suiteName: "StageBarTests")!), size: CGSize = Self.size
    ) async throws -> (StageView, StageModel, NSWindow) {
        let display = FrozenDisplay(
            id: 1, frame: CGRect(origin: .zero, size: size), scale: 1,
            image: Screens.image(width: Int(size.width), height: Int(size.height), boxes: []), windows: []
        )
        let model = StageModel(displays: [display], mode: .area)
        let stage = StageView(display: display, model: model, preferences: preferences)
        let window = NSWindow(contentRect: display.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = stage
        window.orderBack(nil)
        await model.prepare()
        return (stage, model, window)
    }
}
