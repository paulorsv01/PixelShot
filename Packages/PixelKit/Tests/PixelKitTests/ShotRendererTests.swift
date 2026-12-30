import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import PixelKit

@Suite struct ShotRendererTests {
    private let white = Canvas(width: 200, height: 100).image

    @Test func keepsPixelsUntouchedWithoutEdits() throws {
        let canvas = Canvas(width: 40, height: 30)
        canvas.fill(PixelRect(x: 0, y: 0, width: 5, height: 5), .blue)
        let output = try #require(ShotRenderer().render(canvas.image, document: ShotDocument()))
        #expect(PixelBuffer(output)?.bytes == canvas.buffer.bytes)
    }

    @Test func cropUsesTopLeftCoordinates() throws {
        let canvas = Canvas(width: 40, height: 30)
        canvas.fill(PixelRect(x: 10, y: 4, width: 6, height: 6), .blue)
        let document = ShotDocument(crop: PixelRect(x: 10, y: 4, width: 6, height: 6))
        let output = try #require(ShotRenderer().render(canvas.image, document: document))
        let buffer = try #require(PixelBuffer(output))
        #expect(buffer.width == 6 && buffer.height == 6)
        #expect(buffer.color(0, 0)[2] > 200 && buffer.color(0, 0)[0] < 60)
        #expect(buffer.color(5, 5) == buffer.color(0, 0))
    }

    @Test func redactionIsOpaqueToTheEdgeOfItsArea() throws {
        let canvas = Canvas(width: 40, height: 30, background: .blue)
        let document = ShotDocument(layers: [Layer(content: .redaction(CGRect(x: 10.5, y: 5.5, width: 9, height: 9)), style: .init(isFilled: true))])
        let output = try #require(ShotRenderer().render(canvas.image, document: document))
        let buffer = try #require(PixelBuffer(output))
        for point in [(10, 5), (19, 14), (15, 10)] {
            #expect(buffer.color(point.0, point.1)[2] < 60, "Pixel \(point) shows through")
        }
        #expect(buffer.color(9, 10)[2] > 200)
    }

    /// The frozen screen only draws this part again, so whatever is outside of it would stay behind the pointer.
    @Test(arguments: [CGFloat(1), 2]) func `A live measurement never draws outside of its area`(scale: CGFloat) throws {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 300), renderer = ShotRenderer(scale: scale)
        let rect = PixelRect(x: 60, y: 40, width: 200, height: 120), sample = (color: PixelColor(red: 200, green: 30, blue: 30), text: "#C81E1E")
        let lives = [PixelPoint(x: 100, y: 90), PixelPoint(x: 255, y: 155)].flatMap { pointer in [
            LiveMeasurement(EdgeSpan(origin: pointer, rect: rect), keeping: .vertical, ruler: .pixels),
            LiveMeasurement(rect, at: pointer, ruler: .pixels), LiveMeasurement(rect, at: pointer, ruler: .pixels, isKept: false),
        ] } + [LiveMeasurement(rect, at: PixelPoint(x: 398, y: 298), ruler: .pixels)]
        for live in lives {
            let paper = Canvas(width: 400, height: 300)
            paper.context.translateBy(x: 0, y: 300)
            paper.context.scaleBy(x: 1, y: -1)
            renderer.draw(live, sample: sample, accent: .yellow, canvas: canvas, over: nil, in: paper.context)
            #expect(!paper.buffer.bytes.allSatisfy { $0 == 255 })
            paper.context.setFillColor(.white)
            paper.context.fill(renderer.area(of: live, sample: sample.text, canvas: canvas).insetBy(dx: -1, dy: -1))
            #expect(paper.buffer.bytes.allSatisfy { $0 == 255 })
        }
    }

    /// A line that is thicker, blurred or outside the object hides the pixels being measured.
    @Test func anOutlineIsOnePixelInsideTheObject() throws {
        let canvas = Canvas(width: 60, height: 60)
        let document = ShotDocument(layers: [Layer(content: .bounds(PixelRect(x: 10, y: 10, width: 20, height: 12)))])
        let output = try #require(ShotRenderer().render(canvas.image, document: document))
        let buffer = try #require(PixelBuffer(output))
        #expect(buffer.color(9, 15) == [255, 255, 255, 255])
        #expect(buffer.color(10, 15) == buffer.color(29, 15))
        #expect(buffer.color(10, 15)[2] < 60)
        #expect(buffer.color(11, 15) == buffer.color(15, 15))
        #expect(buffer.color(30, 15) == [255, 255, 255, 255])
    }

    @Test(arguments: [LayerColor.white, .black]) func measurementsStandOutFromTheBackground(color: LayerColor) throws {
        let canvas = Canvas(width: 60, height: 60)
        canvas.context.setFillColor(color.cgColor)
        canvas.context.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
        let line = Layer(content: .distance(from: CGPoint(x: 5, y: 50), to: CGPoint(x: 55, y: 50)))
        let output = try #require(ShotRenderer().render(canvas.image, document: ShotDocument(layers: [line])))
        let buffer = try #require(PixelBuffer(output))
        func luminance(_ y: Int) -> Double {
            let channels = buffer.color(30, y).prefix(3).map { pow(Double($0) / 255, 2.2) }
            return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722 + 0.05
        }
        let contrast = max(luminance(50), luminance(56)) / min(luminance(50), luminance(56))
        #expect(contrast > 3)
    }

    @Test(arguments: [(Backdrop.Ratio.automatic, 220, 120), (.square, 220, 220), (.wide, 220, 124)])
    func backdropAddsRoomAndRespectsTheRatio(ratio: Backdrop.Ratio, width: Int, height: Int) throws {
        let document = ShotDocument(backdrop: Backdrop(fill: .windowColor, padding: 0.05, ratio: ratio))
        let output = try #require(ShotRenderer().render(white, document: document))
        #expect(output.width == width && output.height == height)
    }

    /// Something that enlarges the original would be a way around every redaction.
    @Test(arguments: Layer.RedactionLook.allCases) func aLoupeShowsNothingOfWhatIsRedacted(look: Layer.RedactionLook) throws {
        func bytes(isLower: Bool) throws -> [UInt8] {
            let canvas = Canvas(width: 200, height: 100)
            // The mosaic takes two colours from what it covers, so they stay the same and change places.
            for x in 0 ..< 5 { canvas.fill(PixelRect(x: 20 + x * 4, y: isLower ? 30 : 20, width: 2, height: 6), .black) }
            let area = CGRect(x: 16, y: 16, width: 28, height: 24)
            let document = ShotDocument(layers: [
                Layer(content: .loupe(Loupe(area.insetBy(dx: -4, dy: -4), center: CGPoint(x: 140, y: 50), zoom: 2))),
                Layer(content: .redaction(area), style: .init(redaction: look)),
            ])
            let picture = try #require(ShotRenderer().render(canvas.image, document: document))
            return try #require(PixelBuffer(picture)).bytes
        }
        #expect(try bytes(isLower: false) == bytes(isLower: true))
    }

    @Test func aLoupeShowsItsPartLarger() throws {
        let canvas = Canvas(width: 200, height: 100)
        canvas.fill(PixelRect(x: 20, y: 20, width: 4, height: 4), .blue)
        let loupe = Layer(content: .loupe(Loupe(CGRect(x: 12, y: 12, width: 20, height: 20), center: CGPoint(x: 140, y: 50), zoom: 4)))
        let picture = try #require(ShotRenderer().render(canvas.image, document: ShotDocument(layers: [loupe])))
        let output = try #require(PixelBuffer(picture))
        #expect(output.color(140, 50) == output.color(22, 22))
        #expect(output.color(134, 44) == output.color(22, 22) && output.color(128, 38) == output.color(100, 5))
    }

    @Test func aBackdropFromBeforeGradientsLooksLikeItDid() throws {
        let stored = Data(#"{"fill":"windowColor","padding":0.1,"ratio":"square"}"#.utf8)
        #expect(try JSONDecoder().decode(Backdrop.self, from: stored) == Backdrop(fill: .windowColor, padding: 0.1, ratio: .square))
    }

    @Test func aGradientGoesFromOneCornerToTheOther() throws {
        let document = ShotDocument(backdrop: Backdrop(fill: .gradient, gradient: .night, padding: 0.2, shadow: 0))
        let picture = try #require(ShotRenderer().render(white, document: document))
        let output = try #require(PixelBuffer(picture))
        func expect(_ x: Int, _ y: Int, _ color: CGColor?) throws {
            let expected = try #require(color?.components)
            for (channel, value) in output.color(x, y).prefix(3).enumerated() { #expect(abs(Double(value) - expected[channel] * 255) < 4) }
        }
        try expect(1, 1, Backdrop.Gradient.night.colors.first)
        try expect(output.width - 2, output.height - 2, Backdrop.Gradient.night.colors.last)
    }

    @Test func wallpaperFallsBackToTheWindowColour() throws {
        let document = ShotDocument(backdrop: Backdrop(fill: .wallpaper))
        let output = try #require(ShotRenderer().render(white, document: document, wallpaper: nil))
        #expect(PixelBuffer(output)?.color(1, 1)[3] == 255)
    }

    @Test func pngRemembersTheScreenScale() throws {
        let data = try ImageFile.png(white, scale: 2)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect((properties[kCGImagePropertyDPIWidth] as? Double)?.rounded() == 144)
    }

    @Test func rulerConvertsOnlyWithAKnownScale() throws {
        #expect(Ruler.pixels.label(48) == "48")
        #expect(Ruler(unit: .pt, pixelsPerUnit: 2).label(width: 232, height: 57) == "116 × \(28.5.formatted()) pt")
        let calibrated = try #require(Ruler(unit: .dp, pixels: 66, knownLength: 48))
        #expect(calibrated.label(33) == "24 dp")
        #expect(Ruler(unit: .dp, pixels: 0, knownLength: 48) == nil)
    }

    /// Notes are read one by one, so none of them can hide another or be cut by the edge of the picture.
    @Test func notesStayInsideThePictureAndApart() {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 300)
        let style = Layer.Style(lineWidth: 2)
        let layers = [
            Layer(content: .rectangle(CGRect(x: 2, y: 2, width: 80, height: 30)), style: style, label: "At the very top"),
            Layer(content: .rectangle(CGRect(x: 4, y: 40, width: 80, height: 30)), style: style, label: "Right below it"),
            Layer(content: .counter(center: CGPoint(x: 385, y: 60), number: 1), style: style, label: "At the right edge"),
            Layer(content: .arrow(from: CGPoint(x: 390, y: 290), to: CGPoint(x: 200, y: 200)), style: style, label: "In the corner"),
        ]
        let frames = Array(ShotRenderer().noteFrames(of: layers, ruler: .pixels, canvas: canvas).values)
        #expect(frames.count == 4)
        for (index, frame) in frames.enumerated() {
            #expect(canvas.contains(frame))
            #expect(!frames[(index + 1)...].contains { $0.intersects(frame) })
        }
    }

    /// Every frame drawn while a layer moves asks for its shape again. If the answer changed, the line would shake.
    @Test func aHandDrawnLayerKeepsItsShapeWhenItMoves() throws {
        let layer = Layer(
            content: .rectangle(CGRect(x: 30, y: 30, width: 60, height: 30)), style: Layer.Style(isHandDrawn: true)
        )
        func pixels(_ layer: Layer, from corner: PixelRect) throws -> [UInt8] {
            let output = try #require(ShotRenderer().render(white, document: ShotDocument(layers: [layer], crop: corner)))
            return try #require(PixelBuffer(output)).bytes
        }
        let still = try pixels(layer, from: PixelRect(x: 20, y: 20, width: 80, height: 50))
        let moved = try pixels(layer.translated(by: CGVector(dx: 40, dy: 10)), from: PixelRect(x: 60, y: 30, width: 80, height: 50))
        #expect(still == moved)
        #expect(Set(still).count > 1)
    }
}
