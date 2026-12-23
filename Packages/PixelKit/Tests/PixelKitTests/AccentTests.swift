import CoreGraphics
import Foundation
import Testing
@testable import PixelKit

struct AccentTests {
    private func pixel(_ color: CGColor) throws -> PixelColor {
        let parts = try #require(color.components).map { UInt8(($0 * 255).rounded()) }
        return PixelColor(red: parts[0], green: parts[1], blue: parts[2])
    }

    /// Dark text goes on top of the bright one, and lines of one point have to be found on any screen.
    @Test(arguments: Accent.allCases) func `Every accent can be read and seen`(accent: Accent) throws {
        let ink = PixelColor(red: 28, green: 26, blue: 18)
        let (black, white) = (PixelColor(red: 0, green: 0, blue: 0), PixelColor(red: 255, green: 255, blue: 255))
        let (bright, deep) = try (pixel(accent.cgColor), pixel(accent.deepColor))
        #expect(Contrast(foreground: ink, background: bright).ratio >= 7)
        #expect(Contrast(foreground: bright, background: black).ratio >= 7)
        #expect(Contrast(foreground: deep, background: white).ratio >= 3)
    }

    @Test func `A measurement keeps the accent it was made with`() throws {
        let layer = Layer(content: .bounds(PixelRect(x: 10, y: 10, width: 60, height: 40)), accent: .blue)
        let stored = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
        #expect(stored == layer)
        for (background, color) in [(LayerColor.black, Accent.blue.cgColor), (.white, Accent.blue.deepColor)] {
            let image = Canvas(width: 100, height: 80, background: background.cgColor).image
            let drawn = try #require(ShotRenderer().render(image, document: ShotDocument(layers: [stored])))
            #expect(try #require(PixelBuffer(drawn)).color(at: PixelPoint(x: 10, y: 30)) == pixel(color))
        }
    }

    @Test func `Measurements from before there were accents stay yellow`() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","content":{"guide":{"_0":"horizontal","position":20}},"style":{"color":"red","lineWidth":4,"isFilled":false}}"#
        let layer = try JSONDecoder().decode(Layer.self, from: Data(old.utf8))
        let image = Canvas(width: 60, height: 40, background: .gray(0)).image
        let drawn = try #require(ShotRenderer().render(image, document: ShotDocument(layers: [layer])))
        #expect(try #require(PixelBuffer(drawn)).color(at: PixelPoint(x: 30, y: 20)) == pixel(Accent.yellow.cgColor))
    }
}
