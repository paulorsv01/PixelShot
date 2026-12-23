import AppKit
import PixelKit
import Testing
@testable import PixelShot

final class OpeningTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "OpeningTests-\(UUID().uuidString)")
    private let pasteboard = NSPasteboard.withUniqueName()
    private let picture = Screens.image(width: 80, height: 60, boxes: [PixelRect(x: 0, y: 0, width: 20, height: 20)])

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func aFileBecomesACaptureWithItsNameAndScale() async throws {
        let file = folder.appending(path: "mock 3.png")
        try ImageFile.png(picture, scale: 2).write(to: file)
        let library = ShotLibrary(store: ShotStore(root: folder.appending(path: "History")))
        let record = try await library.add(contentsOf: file)
        #expect(record.kind == .imported && record.title == "mock 3" && record.scale == 2)
        #expect(library.records == [record])
        #expect(try library.store.image(record.id).width == 80)
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func somethingElseIsRefusedAndLeavesNothing() async throws {
        let file = folder.appending(path: "notes.png")
        try Data("not a picture".utf8).write(to: file)
        let library = ShotLibrary(store: ShotStore(root: folder.appending(path: "History")))
        await #expect(throws: ImageFileError.self) { try await library.add(contentsOf: file) }
        #expect(library.records.isEmpty)
    }

    /// Copying a file in the Finder also puts its icon on the clipboard.
    @Test func aCopiedFileComesBeforeItsIcon() throws {
        let file = folder.appending(path: "shot.png")
        try ImageFile.png(picture, scale: 2).write(to: file)
        #expect(pasteboard.picture == nil)
        let item = NSPasteboardItem()
        item.setString(file.absoluteString, forType: .fileURL)
        item.setData(try ImageFile.png(Screens.image(width: 16, height: 16, boxes: []), scale: 1), forType: .png)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        let found = try #require(pasteboard.picture)
        #expect(found.image.width == 80 && found.scale == 2)
    }
}
