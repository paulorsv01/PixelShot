import CoreGraphics
import Foundation
import Testing
@testable import PixelKit

struct PastedPictureTests {
    private let sheet = Canvas(width: 200, height: 120).image
    private let blue = Canvas(width: 40, height: 20, background: .blue).image
    private let renderer = ShotRenderer(scale: 1)

    private func pasted(_ frame: CGRect) throws -> Layer { try Layer(content: .picture(PastedPicture(blue, frame: frame))) }

    @Test func aPictureComesBackFromTheHistory() throws {
        let document = try ShotDocument(layers: [pasted(CGRect(x: 10, y: 10, width: 80, height: 40))])
        let stored = try JSONDecoder().decode(ShotDocument.self, from: JSONEncoder().encode(document))
        #expect(stored == document)
        let rendered = try #require(renderer.render(sheet, document: stored))
        let image = try #require(PixelBuffer(rendered))
        #expect(image.color(50, 30) == PixelBuffer(blue)?.color(0, 0))
        #expect(image.color(95, 30) == [255, 255, 255, 255])
    }

    /// Whatever was pasted would otherwise stay readable in the file next to the covered capture.
    @Test(arguments: Layer.RedactionLook.allCases) func aRedactionAlsoCoversWhatWasPasted(look: Layer.RedactionLook) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "PastedPictureTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ShotStore(root: folder)
        var record = ShotRecord(createdAt: .now, kind: .area, pixelWidth: 200, pixelHeight: 120, scale: 1)
        try store.add(record, image: sheet)
        record.document.layers = try [
            // Even when somebody put the redaction there first.
            Layer(content: .redaction(CGRect(x: 0, y: 0, width: 60, height: 120)), style: .init(redaction: look)),
            pasted(CGRect(x: 20, y: 40, width: 80, height: 40)),
        ]
        let saved = try store.saveEdits(record)
        #expect(saved.document.layers.isEmpty)
        #expect(try store.record(record.id).document.layers.isEmpty)
        let image = try #require(PixelBuffer(store.image(record.id)))
        let color = try #require(PixelBuffer(blue)?.color(0, 0))
        // What isn't covered stays on the picture, now as a part of it.
        #expect(image.color(80, 60) == color)
        if look == .solid { #expect(image.color(40, 60) != color) }
    }

    @Test func aCornerKeepsTheShapeAndTheOppositeOne() throws {
        let layer = try pasted(CGRect(x: 50, y: 40, width: 40, height: 20))
        #expect(layer.movingHandle(2, to: CGPoint(x: 130, y: 50), renderer: renderer).frame(renderer: renderer, canvas: .null)
            == CGRect(x: 50, y: 40, width: 80, height: 40))
        #expect(layer.movingHandle(0, to: CGPoint(x: 70, y: 0), renderer: renderer).frame(renderer: renderer, canvas: .null)
            == CGRect(x: -30, y: 0, width: 120, height: 60))
        // Past the opposite corner it stays small instead of turning around.
        let small = layer.movingHandle(2, to: CGPoint(x: 0, y: 0), renderer: renderer).frame(renderer: renderer, canvas: .null)
        #expect(small.origin == CGPoint(x: 50, y: 40) && small.width == 32)
    }

    /// A photo of a phone has more pixels than most screens.
    @Test func aLargePictureFitsOnTheCapture() throws {
        let large = Canvas(width: 900, height: 600, background: .blue).image
        let picture = try PastedPicture(large, enlargement: 1, center: CGPoint(x: 195, y: 60), in: CGRect(x: 0, y: 0, width: 200, height: 120))
        #expect(picture.frame == CGRect(x: 92, y: 24, width: 108, height: 72))
        #expect(picture.image.width == 200)
    }
}
