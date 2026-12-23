import CoreGraphics
import Testing
@testable import PixelKit

struct EraserTests {
    private func erased(_ canvas: Canvas, _ areas: PixelRect...) throws -> PixelBuffer {
        let layers = areas.map { Layer(content: .redaction($0.cgRect), style: .init(redaction: .erased)) }
        let picture = try #require(ShotRenderer().render(canvas.image, document: ShotDocument(layers: layers)))
        return try #require(PixelBuffer(picture))
    }

    /// A word in a table goes away and the line that passes behind it doesn't.
    @Test func whatIsAroundGoesOnThroughTheArea() throws {
        let canvas = Canvas(width: 120, height: 60)
        canvas.fill(PixelRect(x: 0, y: 30, width: 120, height: 30), .gray(0.9))
        canvas.fill(PixelRect(x: 0, y: 28, width: 120, height: 2), .gray(0.4))
        let expected = try #require(PixelBuffer(canvas.image))
        canvas.fill(PixelRect(x: 40, y: 18, width: 30, height: 24), .blue)
        let output = try erased(canvas, PixelRect(x: 36, y: 14, width: 40, height: 32))
        for y in 0 ..< 60 { for x in [37, 56, 74] {
            #expect(abs(Int(output.color(x, y)[0]) - Int(expected.color(x, y)[0])) < 12, "at \(x), \(y)")
        } }
    }

    /// Something that touches the area from one side only is not pulled across all of it.
    @Test func aWordNextToTheAreaIsNotSmearedOverIt() throws {
        let canvas = Canvas(width: 120, height: 60)
        canvas.fill(PixelRect(x: 10, y: 20, width: 30, height: 8), .black)
        let output = try erased(canvas, PixelRect(x: 40, y: 10, width: 50, height: 30))
        for x in [41, 45, 65] { #expect(output.color(x, 24)[0] > 235, "at \(x)") }
    }

    /// The pixels next to one redaction can be the secret of the other.
    @Test func twoAreasNextToEachOtherDontShowWhatIsUnderTheOther() throws {
        func hiding(_ color: CGColor) throws -> [UInt8] {
            let canvas = Canvas(width: 120, height: 60)
            canvas.fill(PixelRect(x: 20, y: 20, width: 80, height: 20), color)
            return try erased(canvas, PixelRect(x: 18, y: 18, width: 42, height: 24), PixelRect(x: 60, y: 18, width: 42, height: 24)).bytes
        }
        #expect(try hiding(.blue) == hiding(.black))
    }
}
