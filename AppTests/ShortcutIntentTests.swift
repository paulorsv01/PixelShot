import AppIntents
import PixelKit
import Testing
@testable import PixelShot

struct ShortcutIntentTests {
    private nonisolated static let email = PixelRect(x: 40, y: 60, width: 100, height: 20)
    private nonisolated static let name = PixelRect(x: 160, y: 60, width: 80, height: 20)
    private nonisolated static let page = PictureText(assembling: [.init("ana@example.com", email), .init("Ana", name)])

    private let picture = Screens.image(width: 400, height: 300, boxes: [])

    @Test func `A shortcut covers private data that nobody clicked`() async throws {
        let result = try await CoverPrivateDataIntent.covered(picture, scale: 1, read: { _ in Self.page }, isSmart: false)
        #expect(result.color(90, 70)[0] < 255)
        #expect(result.color(200, 70)[0] == 255)
        #expect(result.width == picture.width)
    }

    @Test func `What Apple Intelligence finds is covered too`() async throws {
        let result = try await CoverPrivateDataIntent.covered(picture, scale: 1, read: { _ in Self.page }, think: { _, _ in
            [PrivateData(kind: .person, text: "Ana", rects: [Self.name])]
        }, isSmart: true)
        #expect(result.color(90, 70)[0] < 255)
        #expect(result.color(200, 70)[0] < 255)
    }

    /// A picture that nobody finished looking at would pass for a covered one.
    @Test func `A shortcut stops when part of the search fails`() async {
        await #expect(throws: CancellationError.self) {
            try await CoverPrivateDataIntent.covered(
                picture, scale: 1, read: { _ in Self.page }, think: { _, _ in throw CancellationError() }, isSmart: true
            )
        }
    }

    @Test func `A backdrop keeps the name and the density of the picture`() async throws {
        let intent = AddBackdropIntent()
        intent.picture = IntentFile(data: try ImageFile.png(picture, scale: 2), filename: "Invoice.heic", type: .png)
        intent.gradient = .sea
        let file = try #require(try await intent.perform().value)
        #expect(file.filename == "Invoice.png")
        #expect(ImageFile.scale(of: file.data) == 2)
        let result = try #require(ImageFile.decode(file.data))
        #expect(result.width > picture.width)
        #expect(result.color(result.width / 2, result.height / 2) == [255, 255, 255, 255])
    }

    @Test func `Shortcuts offers every gradient of the app`() {
        #expect(Set(AddBackdropIntent.Gradient.allCases.map(\.rawValue)) == Set(Backdrop.Gradient.allCases.map(\.rawValue)))
    }
}
