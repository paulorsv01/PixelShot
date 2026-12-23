import AppKit
import PixelKit
import Testing
@testable import PixelShot

/// From the frozen screen to the places where a capture ends up.
@MainActor
struct CaptureTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "CaptureTests-\(UUID().uuidString)")
    private var store: ShotStore { ShotStore(root: folder.appending(path: "History")) }

    @Test(.timeLimit(.minutes(1))) func aCaptureIsTheSameOnTheClipboardInTheHistoryAndInTheFolder() async throws {
        let suite = "CaptureTests-\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        preferences.thumbnailTime = .hidden
        preferences.readsText = false
        preferences.copiesAutomatically = true
        preferences.savesAutomatically = true
        preferences.exportFolder = folder.appending(path: "Exported")
        let pasteboard = NSPasteboard.withUniqueName()
        let app = AppModel(preferences: preferences, capturer: StillScreen(), store: store, pasteboard: pasteboard)

        app.perform(.captureScreen)
        var exported: [URL] = []
        while exported.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
            exported = (try? FileManager.default.contentsOfDirectory(at: preferences.exportFolder, includingPropertiesForKeys: nil)) ?? []
        }

        let id = try #require(app.library.records.first?.id)
        let stored = try Data(contentsOf: store.originalURL(id))
        #expect(pasteboard.data(forType: .png) == stored)
        #expect(try Data(contentsOf: exported[0]) == stored)
        #expect(try store.image(id).color(Screens.left.x + 5, Screens.left.y + 5)[2] > 200)
    }

    /// The history keeps the small pictures it has shown.
    @Test func aCoveredAreaIsAlsoGoneFromTheSmallPicture() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ShotLibrary(store: store) { _ in throw CancellationError() }
        var record = ShotRecord(createdAt: .now, kind: .area, pixelWidth: 400, pixelHeight: 300, scale: 1)
        try await library.add(record, image: Screens.display().image)
        func blue() async throws -> UInt8 {
            let small = try #require(await library.thumbnail(record.id))
            return small.color((Screens.left.x + 50) * small.width / 400, (Screens.left.y + 25) * small.height / 300)[2]
        }
        #expect(try await blue() > 200)

        record.document.layers = [Layer(content: .redaction(Screens.left.cgRect), style: .init(isFilled: true))]
        try await library.saveEdits(record, wallpaper: nil)
        #expect(try await blue() < 60)
    }
}

/// A screen where nothing moves.
private final class StillScreen: ScreenCapturing {
    let isAuthorized = true

    func freeze(excluding _: [CGWindowID], showsPointer _: Bool) async throws -> [FrozenDisplay] { [Screens.display()] }
    func prepare(toExclude _: [CGWindowID]) async {}
    func captureWindow(_: CGWindowID, scale _: CGFloat, showsPointer _: Bool) async throws -> CGImage { Screens.display().image }
    func wallpaper(for _: CGDirectDisplayID) async -> CGImage? { nil }
    func frames(of _: PixelRect, on _: CGDirectDisplayID, scale _: CGFloat, excluding _: [CGWindowID])
        -> AsyncThrowingStream<CGImage, Error> { AsyncThrowingStream { $0.finish() } }
    func record(
        _: RecordingTarget, on _: FrozenDisplay, options _: RecordingOptions, including _: [CGWindowID],
        hidesNotifications _: Bool
    ) async throws -> any ScreenRecording { throw CaptureError.displayUnavailable }
}
