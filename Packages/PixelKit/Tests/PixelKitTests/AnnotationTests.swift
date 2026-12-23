import CoreGraphics
import Foundation
import Testing
@testable import PixelKit

struct AnnotationTests {
    private let renderer = ShotRenderer(scale: 1)
    private let image = Canvas(width: 400, height: 300).image

    private func read(_ json: String) throws -> [Annotation] {
        try JSONDecoder().decode([Annotation].self, from: Data(json.utf8))
    }

    private func document(_ json: String, on image: CGImage? = nil) throws -> ShotDocument {
        var document = ShotDocument()
        try document.apply(read(json), to: image ?? self.image, renderer: renderer)
        return document
    }

    @Test func readsTheDocumentedFormat() throws {
        let layers = try document("""
        [
          {"type": "arrow", "from": [10, 20], "to": [30, 40], "color": "blue", "lineWidth": 6},
          {"type": "redaction", "rect": [5, 6, 70, 8]},
          {"type": "counter", "at": [9, 9], "number": 2},
          {"type": "guide", "axis": "vertical", "position": 12}
        ]
        """).layers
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
        #"{"type": "arrow", "to": [1, 2]}"#, #"{"type": "text", "at": [1, 2], "text": "A", "label": "B"}"#,
        #"{"type": "highlight", "rect": [5, 6, 7, 8], "lable": "Lost"}"#, #"{"type": "line", "to": [1, 2], "label": "A"}"#,
        #"{"type": "redaction", "rect": [5, 6, 0, 8]}"#, #"{"type": "blur", "rect": [5, 6, 7, 8]}"#, #"{"type": "delete"}"#,
        #"{"type": "highlight", "rect": [5, 6, 7, 8], "erased": true}"#,
    ])
    func refusesWhatItCannotDraw(json: String) {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Annotation.self, from: Data(json.utf8)) }
    }

    /// A script reads what is there, changes one thing and sends it back. Whatever got lost on the way would disappear.
    @Test func whatIsWrittenCanBeReadBack() throws {
        let original = try document("""
        [
          {"id": "save", "type": "rectangle", "rect": [50, 60, 80, 30], "label": "Too small", "handDrawn": true},
          {"type": "text", "at": [10, 200], "text": "Two\\nlines", "filled": true, "width": 150},
          {"id": "tip", "type": "arrow", "to": "save", "label": "Tap here"},
          {"type": "line", "from": {"id": "save", "at": [1, 0.5]}, "to": [300, 100], "bend": -0.25},
          {"type": "counter", "at": [20, 20]},
          {"type": "freehand", "points": [[1, 2], [3, 4], [5, 6]]},
          {"type": "distance", "from": [10, 10], "to": [60, 10], "label": "should be 48"},
          {"type": "bounds", "rect": [5, 6, 7, 8]},
          {"type": "loupe", "rect": [100, 40, 20, 10], "at": [60, 150], "zoom": 3, "label": "One pixel off"},
          {"type": "redaction", "rect": [90, 6, 7, 8], "erased": true}
        ]
        """)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let written = try encoder.encode(original.annotations)
        var copy = ShotDocument()
        try copy.apply(JSONDecoder().decode([Annotation].self, from: written), to: image, renderer: renderer)
        #expect(try encoder.encode(copy.annotations) == written)
        #expect(copy.layers.map(\.label) == original.layers.map(\.label))
        #expect(copy.layers.map(\.style) == original.layers.map(\.style))
    }

    @Test func theSameIdReplacesInPlaceAndArrowsFollow() throws {
        var document = try document("""
        [
          {"type": "arrow", "from": [10, 100], "to": "button"},
          {"id": "button", "type": "rectangle", "rect": [200, 80, 40, 40]},
          {"id": "last", "type": "highlight", "rect": [1, 1, 9, 9]}
        ]
        """)
        let tip = try #require(document.layers[0].ends?.to)
        try document.apply(
            read(#"[{"id": "button", "type": "ellipse", "rect": [300, 80, 40, 40]}, {"id": "last", "type": "delete"}]"#),
            to: image, renderer: renderer
        )
        #expect(document.layers.count == 2)
        #expect(document.layers[1].content == .ellipse(CGRect(x: 300, y: 80, width: 40, height: 40)))
        #expect(document.layers[0].ends?.to == CGPoint(x: tip.x + 100, y: tip.y))
    }

    /// Half of a list applied would leave the script not knowing what is on the picture.
    @Test func anUnknownIdChangesNothingAndNamesTheOnesThatExist() throws {
        var document = try document(#"[{"id": "a", "type": "rectangle", "rect": [1, 1, 9, 9]}]"#)
        let before = document
        let error = #expect(throws: UnknownAnnotation.self) {
            try document.apply(
                read(#"[{"id": "a", "type": "delete"}, {"id": "b", "type": "highlight", "rect": [1, 1, 5, 5]}, {"type": "arrow", "from": [1, 1], "to": "c"}]"#),
                to: image, renderer: renderer
            )
        }
        #expect(error?.errorDescription == "There is no annotation \"c\" here. These could be used: b.")
        #expect(document == before)
    }

    @Test func aNoteWithoutAPlaceLooksForACalmOne() throws {
        let canvas = Canvas(width: 400, height: 300)
        // Everything but the right side is covered with stripes.
        for x in stride(from: 0, to: 220, by: 8) { canvas.fill(PixelRect(x: x, y: 0, width: 4, height: 300), .gray(0)) }
        let document = try document(#"[{"type": "arrow", "to": [200, 150], "label": "Look here"}]"#, on: canvas.image)
        let frame = try #require(renderer.noteFrames(
            of: document.layers, ruler: .pixels, canvas: CGRect(x: 0, y: 0, width: 400, height: 300)
        ).values.first)
        #expect(frame.minX >= 220)
        #expect(document.layers[0].ends?.to == CGPoint(x: 200, y: 150))
    }

    @Test func aLongTextBreaksBeforeTheEdgeOfThePicture() throws {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 300)
        let long = try document(#"[{"type": "text", "at": [150, 20], "text": "Words that would go on far past the edge of the picture"}]"#)
        #expect(canvas.contains(long.layers[0].frame(renderer: renderer, canvas: canvas)))
        #expect(long.readingProblems(renderer: renderer, canvas: canvas).isEmpty)

        let bad = try document("""
        [
          {"id": "one", "type": "text", "at": [20, 20], "text": "First"},
          {"id": "two", "type": "text", "at": [30, 25], "text": "Second"},
          {"id": "three", "type": "text", "at": [20, 290], "text": "Third"},
          {"id": "far", "type": "rectangle", "rect": [800, 600, 50, 50]}
        ]
        """)
        #expect(bad.readingProblems(renderer: renderer, canvas: canvas) == [
            "The rectangle \"far\" is outside of the picture, which has 400x300 pixels.",
            "The words of the text \"three\" leave the picture.",
            "The words of the text \"one\" and the text \"two\" overlap.",
        ])
    }
}
