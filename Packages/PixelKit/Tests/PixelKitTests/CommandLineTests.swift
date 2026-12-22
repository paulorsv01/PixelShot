import CoreGraphics
import Foundation
import Testing
@testable import PixelKit

struct ImageComparisonTests {
    @Test func reportsWhereImagesDiffer() throws {
        let before = Canvas(width: 60, height: 40)
        let after = Canvas(width: 60, height: 40)
        after.fill(PixelRect(x: 10, y: 5, width: 4, height: 3), .blue)
        after.fill(PixelRect(x: 30, y: 20, width: 1, height: 1), .gray(0.99))
        let strict = try #require(ImageComparison(before.buffer, after.buffer))
        #expect(strict.differentPixels == 13)
        #expect(strict.bounds == PixelRect(x: 10, y: 5, width: 21, height: 16))
        let tolerant = try #require(ImageComparison(before.buffer, after.buffer, tolerance: 8))
        #expect(tolerant.bounds == PixelRect(x: 10, y: 5, width: 4, height: 3))
        #expect(try #require(ImageComparison(before.buffer, before.buffer)).bounds == nil)
    }

    @Test func imagesOfDifferentSizesCannotBeCompared() {
        #expect(ImageComparison(Canvas(width: 10, height: 10).buffer, Canvas(width: 10, height: 11).buffer) == nil)
    }
}

struct AnnotationTests {
    @Test func readsTheDocumentedFormat() throws {
        let json = """
        [
          {"type": "arrow", "from": [10, 20], "to": [30, 40], "color": "blue", "lineWidth": 6},
          {"type": "redaction", "rect": [5, 6, 70, 8]},
          {"type": "counter", "at": [9, 9], "number": 2},
          {"type": "guide", "axis": "vertical", "position": 12}
        ]
        """
        let layers = try JSONDecoder().decode([Annotation].self, from: Data(json.utf8)).map(\.layer)
        #expect(layers.map(\.content) == [
            .arrow(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 30, y: 40)),
            .redaction(CGRect(x: 5, y: 6, width: 70, height: 8)),
            .counter(center: CGPoint(x: 9, y: 9), number: 2),
            .guide(.vertical, position: 12),
        ])
        #expect(layers[0].style == Layer.Style(color: .blue, lineWidth: 6))
    }

    @Test(arguments: [
        #"{"type": "arrow", "from": [10, 20]}"#, #"{"type": "arrow", "from": [10], "to": [1, 2]}"#,
        #"{"type": "redaction", "rect": [5, 6, 0, 8]}"#, #"{"type": "blur", "rect": [5, 6, 7, 8]}"#,
    ])
    func refusesWhatItCannotDraw(json: String) {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Annotation.self, from: Data(json.utf8)) }
    }
}
