import CoreGraphics
import Testing
@testable import PixelKit

struct PixelColorTests {
    /// The numbers of the examples that WCAG is usually explained with.
    @Test(arguments: [
        ("#000000", 21.0, Contrast.Level.enhanced), ("#767676", 4.54, .text), ("#777777", 4.47, .large), ("#949494", 3.03, .large), ("#CCCCCC", 1.60, .none),
    ])
    func contrastFollowsTheRules(hex: String, ratio: Double, level: Contrast.Level) {
        let value = UInt8(hex.dropFirst().prefix(2), radix: 16)!
        let contrast = Contrast(foreground: .init(red: value, green: value, blue: value), background: .init(red: 255, green: 255, blue: 255))
        #expect(abs(contrast.ratio - ratio) < 0.01)
        #expect(contrast.level == level)
        #expect(contrast.foreground.hex == hex)
    }

    /// The soft edges of letters have more pixels than the letters themselves.
    @Test func textHasTheColorOfItsLettersAndNotOfTheirEdges() throws {
        let canvas = Canvas(width: 300, height: 60, background: .gray(1))
        canvas.write("Salvar alterações", x: 20, y: 16, size: 15, CGColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1))
        let contrast = try #require(canvas.buffer.contrast(in: PixelRect(x: 15, y: 10, width: 200, height: 40)))
        #expect(contrast.background.hex == "#FFFFFF")
        #expect(contrast.foreground.hex == "#333333")
        #expect(canvas.buffer.contrast(in: PixelRect(x: 250, y: 5, width: 20, height: 20)) == nil)
    }

    /// Screens are captured in the colours of the display, while people compare with the ones they wrote.
    @Test func colorsAreGivenInTheSpaceOfDesigns() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 230 / 255, green: 71 / 255, blue: 77 / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let buffer = try #require(context.makeImage().flatMap { PixelBuffer($0) })
        let color = try #require(buffer.color(at: PixelPoint(x: 1, y: 1)))
        #expect(buffer.bytes[0] != 230)
        #expect(abs(Int(color.red) - 230) <= 1 && abs(Int(color.green) - 71) <= 1 && abs(Int(color.blue) - 77) <= 1)
        #expect(buffer.color(at: PixelPoint(x: 4, y: 0)) == nil)
    }
}
