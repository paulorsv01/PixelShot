import AppKit
import PixelKit
import Testing
@testable import PixelShot

@MainActor
struct ComparisonTests {
    private func record(width: Int = 400, height: Int = 300, app: String? = nil, age: TimeInterval = 0, movie: Bool = false) -> ShotRecord {
        ShotRecord(
            createdAt: Date(timeIntervalSinceNow: -age), kind: movie ? .recording : .window, appName: app,
            pixelWidth: width, pixelHeight: height, scale: 1
        )
    }

    private let change = PixelRect(x: 200, y: 180, width: 60, height: 40)

    private func comparison(height: Int = 300) throws -> Comparison {
        let before = record(height: height, age: 60)
        let after = record()
        return try Comparison(before: before, after: after) { [change] in
            $0.id == before.id
                ? Screens.image(width: 400, height: height, boxes: [Screens.left])
                : Screens.image(width: 400, height: 300, boxes: [Screens.left, change])
        }
    }

    @Test func findsWhatChangedInEitherDirection() async throws {
        let comparison = try comparison()
        #expect(comparison.changes == nil)
        await comparison.finished()
        #expect(comparison.changes == [change])
        let before = comparison.before.record.id
        comparison.swap()
        #expect(comparison.after.record.id == before)
        #expect(comparison.changes == [change])
    }

    /// The end of a page that grew is not a change of the part that both have.
    @Test func picturesOfDifferentSizesAreComparedWhereBothAre() async throws {
        let comparison = try comparison(height: 240)
        await comparison.finished()
        #expect(!comparison.haveSameSize)
        #expect(comparison.canvas == CGSize(width: 400, height: 300))
        #expect(comparison.changes == [change])
    }

    @Test func choosingAnotherCaptureComparesAgain() async throws {
        let comparison = try comparison()
        await comparison.finished()
        try comparison.choose(comparison.after.record, as: .before)
        await comparison.finished()
        #expect(comparison.changes == [])
    }

    @Test func theLineStaysOnThePicture() throws {
        let comparison = try comparison()
        comparison.moveLine(to: 1.4)
        #expect(comparison.position == 1)
        comparison.moveLine(to: -2)
        #expect(comparison.position == 0)
    }

    @Test func copyingPutsBothInOnePicture() async throws {
        let comparison = try comparison()
        await comparison.finished()
        comparison.marksChanges = false
        let picture = try #require(comparison.sideBySide(titles: ("Before", "After")))
        #expect(picture.width == 400 * 2 + 24 * 3)
        // The middle of what changed: white before, blue after.
        let y = 24 + 36 + change.y + 20
        #expect(picture.color(24 + change.x + 30, y) == [255, 255, 255, 255])
        #expect(picture.color(24 * 2 + 400 + change.x + 30, y)[2] > 200)
    }

    /// The first guess decides whether the window is useful at once.
    @Test func anEarlierPictureOfTheSameWindowComesFirst() async throws {
        let store = ShotStore(root: FileManager.default.temporaryDirectory.appending(path: "PixelShotTests-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let library = ShotLibrary(store: store) { _ in throw CancellationError() }
        let shot = record(app: "Notes", age: 10)
        let sameWindow = record(app: "Notes", age: 500)
        let sameSize = record(app: "Mail", age: 100)
        let other = record(width: 90, app: "Notes", age: 50)
        let image = Screens.display().image
        for record in [sameWindow, sameSize, other] { try await library.add(record, image: image) }
        #expect(library.counterpart(of: shot)?.id == sameWindow.id)
        try await library.delete(sameWindow.id)
        #expect(library.counterpart(of: shot)?.id == sameSize.id)
        try await library.delete(sameSize.id)
        #expect(library.counterpart(of: shot)?.id == other.id)
        try await library.delete(other.id)
        #expect(library.counterpart(of: shot) == nil)
    }
}
