import AppKit
import PixelKit
import Testing
@testable import PixelShot

final class ExporterTests {
    private let suite = "ExporterTests-\(UUID().uuidString)"
    private let folder = FileManager.default.temporaryDirectory.appending(path: "ExporterTests-\(UUID().uuidString)")
    private let pasteboard = NSPasteboard.withUniqueName()

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func exporter(_ change: (Preferences) -> Void) throws -> ShotExporter {
        let preferences = Preferences(defaults: try #require(UserDefaults(suiteName: suite)))
        preferences.exportFolder = folder
        change(preferences)
        return ShotExporter(preferences: preferences, pasteboard: pasteboard)
    }

    private let record = ShotRecord(createdAt: .now, kind: .area, appName: "Notes", pixelWidth: 80, pixelHeight: 60, scale: 2)

    @Test func savesInTheChosenFormatUnderTheChosenName() async throws {
        let exporter = try exporter {
            $0.picture = PictureOptions(format: .jpeg, isReduced: true)
            $0.fileName = FileNamePattern("{app} shot")
        }
        let picture = FinishedPicture.image(Screens.image(width: 80, height: 60, boxes: []))
        let url = try await exporter.save(picture, of: record)
        #expect(url.lastPathComponent == "Notes shot.jpg")
        #expect(try ImageFile.read(url).width == 40)
        // A second one never replaces the first.
        #expect(try await exporter.save(picture, of: record).lastPathComponent == "Notes shot 2.jpg")
    }

    @Test func theClipboardAlwaysGetsAPNG() async throws {
        let exporter = try exporter { $0.picture = PictureOptions(format: .heic, isReduced: true) }
        try await exporter.copy(.image(Screens.image(width: 80, height: 60, boxes: [])), scale: 2)
        let data = try #require(pasteboard.data(forType: .png))
        #expect(ImageFile.decode(data)?.width == 40)
    }

    @Test func theChosenEndingDecidesTheFormat() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "chosen.heic")
        try await exporter { _ in }.save(.image(Screens.image(width: 80, height: 60, boxes: [])), of: record, to: url)
        #expect(try Data(contentsOf: url).dropFirst(4).prefix(8) == Data("ftypheic".utf8))
    }
}
