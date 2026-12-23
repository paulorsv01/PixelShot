import CoreGraphics
import Foundation
import Testing
@testable import PixelKit

@Suite struct ShotStoreTests {
    private let day: TimeInterval = 86_400

    private func record(age: TimeInterval = 0, favorite: Bool = false, document: ShotDocument = ShotDocument()) -> ShotRecord {
        ShotRecord(
            createdAt: Date(timeIntervalSince1970: 1_800_000_000 - age), kind: .area, appName: "Safari",
            windowTitle: "Budget", isFavorite: favorite, pixelWidth: 80, pixelHeight: 60, scale: 1, document: document
        )
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func secretImage() -> CGImage {
        let canvas = Canvas(width: 80, height: 60)
        canvas.fill(PixelRect(x: 10, y: 10, width: 30, height: 10), .blue)
        return canvas.image
    }

    @Test func reopensACaptureWithEditableLayers() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url)
        let layer = Layer(content: .arrow(from: .zero, to: CGPoint(x: 20, y: 20)))
        let shot = record(document: ShotDocument(layers: [layer], crop: PixelRect(x: 1, y: 2, width: 30, height: 20)))
        try store.add(shot, image: secretImage())
        #expect(store.records() == [shot])
        #expect(try store.image(shot.id).width == 80)
    }

    /// Copying and saving give out this file. Without the edits it would show what was cropped away.
    @Test func theFinishedFileHasTheEdits() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url)
        var shot = record()
        try store.add(shot, image: secretImage())
        #expect(try store.png(shot) == Data(contentsOf: store.originalURL(shot.id)))
        shot.document.crop = PixelRect(x: 40, y: 0, width: 40, height: 60)
        let file = folder.url.appending(path: "finished.png")
        try store.png(store.saveEdits(shot)).write(to: file)
        let cropped = try #require(try PixelBuffer(ImageFile.read(file)))
        #expect(cropped.width == 40)
        #expect(cropped.color(at: PixelPoint(x: 5, y: 15))?.hex == "#FFFFFF")
    }

    /// The style as 0.1 stored it. Failing to read it would lose the capture from the history.
    @Test func readsTheLayersOfTheFirstVersions() throws {
        let json = #"{"id": "6F2B1A34-0F0C-4C0E-9D5B-0D6B1D0F5A11", "content": {"guide": {"_0": "vertical", "position": 5}}, "style": {"color": "blue", "lineWidth": 6, "isFilled": false}}"#
        let layer = try JSONDecoder().decode(Layer.self, from: Data(json.utf8))
        #expect(layer.content == .guide(.vertical, position: 5))
        #expect(layer.style == Layer.Style(color: .blue, lineWidth: 6))
    }

    /// Two secrets in the same place end up as the same files, so nothing in them tells one from the other.
    @Test(arguments: Layer.RedactionLook.allCases) func redactedPixelsNoLongerExistInAnyStoredFile(look: Layer.RedactionLook) throws {
        func files(hiding rects: [PixelRect]) throws -> [[UInt8]] {
            let folder = TemporaryFolder()
            let store = ShotStore(root: folder.url)
            let canvas = Canvas(width: 80, height: 40)
            for rect in rects { canvas.fill(rect, .blue) }
            var shot = record()
            try store.add(shot, image: canvas.image)
            shot.document.layers = [Layer(content: .redaction(CGRect(x: 9.4, y: 9.4, width: 41, height: 21)), style: .init(redaction: look))]
            #expect(try store.saveEdits(shot).document.redactions.isEmpty)
            return try [store.originalURL(shot.id), store.thumbnailURL(shot.id)].map {
                try #require(try PixelBuffer(ImageFile.read($0))).bytes
            }
        }
        let first = try files(hiding: [PixelRect(x: 10, y: 10, width: 6, height: 18)])
        let second = try files(hiding: [PixelRect(x: 30, y: 12, width: 3, height: 9), PixelRect(x: 40, y: 20, width: 8, height: 6)])
        #expect(first == second)
    }

    /// The words are found by searching the history, so they have to go away with the pixels.
    @Test func coveredWordsAreGoneFromTheTextToo() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url)
        var shot = record()
        try store.add(shot, image: secretImage())
        let text = PictureText(assembling: [.init("kitten-42", PixelRect(x: 10, y: 10, width: 30, height: 10))])
        try store.saveText(text, of: shot.id)
        #expect(store.text(of: shot.id) == text)
        shot.document.layers = [Layer(content: .rectangle(CGRect(x: 9, y: 9, width: 31, height: 11)))]
        try store.saveEdits(shot)
        #expect(store.hasText(of: shot.id))
        shot.document.layers.append(Layer(content: .redaction(CGRect(x: 9, y: 9, width: 31, height: 11))))
        try store.saveEdits(shot)
        #expect(store.text(of: shot.id) == nil)
    }

    @Test func searchLooksAtNamesAndAtWhatIsWritten() {
        var shot = record()
        shot.name = "Checkout"
        #expect(shot.matches("checkout sessao", text: "Sua sessão terminou"))
        #expect(!shot.matches("checkout sessao"))
        #expect(!shot.matches("checkout amanhã", text: "Sua sessão terminou"))
    }

    @Test func pruneDropsOldCapturesButKeepsFavourites() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url)
        let recent = record(age: day)
        let old = record(age: 40 * day)
        let oldFavorite = record(age: 40 * day, favorite: true)
        for shot in [recent, old, oldFavorite] { try store.add(shot, image: secretImage()) }

        let removed = store.prune(RetentionPolicy(maxAge: 30 * day, maxBytes: nil), now: now)
        #expect(removed == [old.id])
        #expect(Set(store.records().map(\.id)) == [recent.id, oldFavorite.id])
    }

    @Test func pruneRemovesTheOldestFirstWhenTheBudgetIsExceeded() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url)
        let shots = (0 ..< 3).map { record(age: Double($0) * day) }
        for shot in shots { try store.add(shot, image: secretImage()) }
        let budget = store.totalBytes(of: shots) * 2 / 3
        #expect(store.prune(RetentionPolicy(maxAge: nil, maxBytes: budget), now: now) == [shots[2].id])
    }

    @Test func oneUnreadableCaptureDoesNotHideTheOthers() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url)
        let good = record()
        let broken = record(age: day)
        for shot in [good, broken] { try store.add(shot, image: secretImage()) }
        let json = store.originalURL(broken.id).deletingLastPathComponent().appending(path: "shot.json")
        try Data("{".utf8).write(to: json)
        #expect(store.records().map(\.id) == [good.id])
    }

    @Test func searchLooksAtEveryNameOfACapture() {
        var shot = record()
        shot.name = "Card spacing"
        #expect(shot.matches("safari card"))
        #expect(shot.matches(""))
        #expect(!shot.matches("figma"))
    }

    @Test func aFramedCaptureKeepsItsWallpaperUntilTheBackdropIsRemoved() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url)
        let image = Canvas(width: 40, height: 30).image
        var record = ShotRecord(createdAt: .now, kind: .area, pixelWidth: 40, pixelHeight: 30, scale: 1)
        try store.add(record, image: image)

        record.document.backdrop = Backdrop(fill: .wallpaper, padding: 0.2)
        record = try store.saveEdits(record, wallpaper: Canvas(width: 80, height: 60, background: .blue).image)
        let corner = try #require(PixelBuffer(store.render(record))).color(0, 0)
        #expect(corner[2] > 200 && corner[0] < 60)

        record.document.backdrop.fill = .none
        try store.saveEdits(record)
        #expect(store.wallpaper(record.id) == nil)
    }

    // MARK: - Recordings

    private func recording(age: TimeInterval = 0, favorite: Bool = false) -> ShotRecord {
        ShotRecord(
            createdAt: Date(timeIntervalSince1970: 1_800_000_000 - age), kind: .recording, appName: "Safari",
            isFavorite: favorite, pixelWidth: 80, pixelHeight: 60, scale: 1, duration: 12.5
        )
    }

    /// The store never looks inside, so any bytes will do.
    private func movie(in folder: URL, bytes: Int = 200_000) throws -> URL {
        let url = folder.appending(path: "\(UUID().uuidString).mp4")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    @Test func aRecordingIsMovedIntoTheHistory() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url.appending(path: "History"))
        let source = try movie(in: folder.url)
        let shot = recording()
        try store.add(shot, movie: source, firstFrame: secretImage())
        #expect(store.records() == [shot])
        #expect(try Data(contentsOf: store.movieURL(shot)).count == 200_000)
        #expect(!FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
        #expect(try ImageFile.read(store.thumbnailURL(shot.id)).width == 80)
    }

    @Test func aRecordingThatCannotBeStoredStaysWhereItWas() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url.appending(path: "History"))
        let source = try movie(in: folder.url)
        let shot = recording()
        try store.add(shot, movie: source, firstFrame: secretImage())
        let second = try movie(in: folder.url)
        #expect(throws: (any Error).self) { try store.add(shot, movie: second, firstFrame: secretImage()) }
        #expect(FileManager.default.fileExists(atPath: second.path(percentEncoded: false)))
    }

    @Test func recordingsNeverPushScreenshotsOut() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url.appending(path: "History"))
        let screenshot = record(age: 20 * day)
        try store.add(screenshot, image: secretImage())
        let recordings = try (0 ..< 3).map { index in
            let shot = recording(age: Double(index) * day)
            try store.add(shot, movie: movie(in: folder.url), firstFrame: secretImage())
            return shot
        }
        let policy = RetentionPolicy(maxAge: nil, maxBytes: 100_000, maxRecordingBytes: 500_000)
        #expect(store.prune(policy, now: now) == [recordings[2].id])
        #expect(store.records().map(\.id) == [recordings[0].id, recordings[1].id, screenshot.id])
    }

    @Test func editingAMovieKeepsTheOriginalAndCanBeUndone() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url.appending(path: "History"))
        var shot = recording()
        var pointer = PointerTrack()
        pointer.note(CGPoint(x: 0.25, y: 0.5), clicked: true, at: 1.5)
        try store.add(shot, movie: movie(in: folder.url), firstFrame: secretImage(), pointer: pointer)

        shot.edit = MovieEdit(keeping: 2 ... 5)
        try store.saveMovieEdit(shot, movie: movie(in: folder.url, bytes: 500), firstFrame: secretImage())
        let saved = try store.record(shot.id)
        #expect(saved.playedDuration == 3)
        #expect(store.pointer(of: shot.id) == pointer)
        #expect(try Data(contentsOf: store.movieURL(saved)).count == 500)
        #expect(try Data(contentsOf: store.originalMovieURL(shot.id)).count == 200_000)

        // What was covered is gone from the recording itself.
        try store.saveMovieEdit(shot, movie: movie(in: folder.url, bytes: 500), redacted: movie(in: folder.url, bytes: 190_000), firstFrame: secretImage())
        #expect(try Data(contentsOf: store.originalMovieURL(shot.id)).count == 190_000)

        shot.edit = nil
        try store.saveMovieEdit(shot, movie: nil, firstFrame: secretImage())
        #expect(try Data(contentsOf: store.movieURL(store.record(shot.id))).count == 190_000)
        #expect(store.totalBytes(of: [shot]) < 250_000)
    }

    @Test func aRecordingTrimmedBefore04StaysTrimmed() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url.appending(path: "History"))
        let shot = recording()
        try store.add(shot, movie: movie(in: folder.url), firstFrame: secretImage())
        let file = folder.url.appending(path: "History/\(shot.id.uuidString)/shot.json")
        var stored = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        stored["trim"] = [2, 5]
        try JSONSerialization.data(withJSONObject: stored).write(to: file)
        #expect(try store.record(shot.id).edit == MovieEdit(keeping: 2 ... 5))
    }
}
