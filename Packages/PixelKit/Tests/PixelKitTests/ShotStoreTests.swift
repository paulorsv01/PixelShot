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

    @Test func redactedPixelsNoLongerExistInAnyStoredFile() throws {
        let folder = TemporaryFolder()
        let store = ShotStore(root: folder.url)
        var shot = record()
        try store.add(shot, image: secretImage())
        shot.document.layers = [Layer(content: .redaction(CGRect(x: 9.4, y: 9.4, width: 31, height: 11)))]
        let saved = try store.saveEdits(shot)

        #expect(saved.document.redactions.isEmpty)
        for url in [store.originalURL(shot.id), store.thumbnailURL(shot.id)] {
            let buffer = try #require(try PixelBuffer(ImageFile.read(url)))
            let leaked = (0 ..< buffer.height).contains { y in
                (0 ..< buffer.width).contains { x in
                    let color = buffer.color(x, y)
                    return Int(color[2]) - Int(color[0]) > 60
                }
            }
            #expect(!leaked, "\(url.lastPathComponent) still shows the covered content")
        }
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
        let budget = store.totalBytes() * 2 / 3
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
}
