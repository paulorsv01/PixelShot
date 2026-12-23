import CoreGraphics
import Foundation
import Testing
@testable import PixelKit

@Suite struct EdgeDetectorTests {
    /// Two cards 24 px apart, on a page that is 300 px wide.
    private func cards() -> EdgeDetector {
        let canvas = Canvas(width: 300, height: 200)
        canvas.fill(PixelRect(x: 20, y: 40, width: 100, height: 80), .gray(0.8))
        canvas.fill(PixelRect(x: 144, y: 40, width: 100, height: 80), .gray(0.8))
        return EdgeDetector(buffer: canvas.buffer)
    }

    @Test func measuresTheExactGapBetweenTwoObjects() throws {
        let span = try #require(cards().span(at: PixelPoint(x: 130, y: 60)))
        #expect(span.rect.x == 120)
        #expect(span.rect.width == 24)
        #expect(span.rect.height == 200)
    }

    @Test func measuresAnObjectFromTheInside() throws {
        let span = try #require(cards().span(at: PixelPoint(x: 50, y: 50)))
        #expect(span.rect == PixelRect(x: 20, y: 40, width: 100, height: 80))
    }

    @Test func returnsNothingOutsideTheImage() {
        #expect(cards().span(at: PixelPoint(x: 300, y: 10)) == nil)
        #expect(cards().span(at: PixelPoint(x: -1, y: 10)) == nil)
    }

    @Test func shrinksALooseSelectionToTheObject() {
        let loose = PixelRect(x: 5, y: 20, width: 130, height: 130)
        #expect(cards().object(in: loose) == PixelRect(x: 20, y: 40, width: 100, height: 80))
    }

    @Test func findsNothingInAnEmptySelection() {
        #expect(cards().object(in: PixelRect(x: 250, y: 0, width: 40, height: 30)) == nil)
    }

    @Test func toleranceDecidesWhetherASoftShadowIsAnEdge() throws {
        let canvas = Canvas(width: 100, height: 20)
        canvas.fill(PixelRect(x: 60, y: 0, width: 10, height: 20), .gray(0.96))
        canvas.fill(PixelRect(x: 70, y: 0, width: 30, height: 20), .gray(0.2))
        let start = PixelPoint(x: 10, y: 10)
        #expect(EdgeDetector(buffer: canvas.buffer, tolerance: 4).span(at: start)?.rect.width == 60)
        #expect(EdgeDetector(buffer: canvas.buffer, tolerance: 20).span(at: start)?.rect.width == 70)
    }

    /// The most common backgrounds behind white cards on iOS, Android and the web.
    @Test(arguments: [(242, 242, 247), (243, 237, 247), (245, 245, 245)])
    func seesWhiteCardsOnALightBackground(red: Int, green: Int, blue: Int) throws {
        let background = CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        let canvas = Canvas(width: 200, height: 200, background: background)
        canvas.fill(PixelRect(x: 16, y: 20, width: 168, height: 52), .white)
        canvas.fill(PixelRect(x: 16, y: 107, width: 168, height: 52), .white)
        let detector = EdgeDetector(buffer: canvas.buffer)
        #expect(detector.span(at: PixelPoint(x: 100, y: 90))?.rect.height == 35)
        #expect(detector.object(in: PixelRect(x: 4, y: 10, width: 192, height: 80)) == PixelRect(x: 16, y: 20, width: 168, height: 52))
    }

    @Test func guidesSnapToANearbyEdgeOnly() {
        let detector = cards()
        #expect(detector.guidePosition(.vertical, near: PixelPoint(x: 23, y: 60)) == 20)
        #expect(detector.guidePosition(.vertical, near: PixelPoint(x: 60, y: 60)) == 60)
        #expect(detector.guidePosition(.horizontal, near: PixelPoint(x: 60, y: 117)) == 120)
    }

    // MARK: - Synthetic screens and sensitivity levels

    /// Catches false stops in empty space when measuring gaps or objects over a smooth gradient.
    @Test func crossesASmoothGradientWithoutFalseStops() throws {
        let canvas = Canvas(width: 300, height: 200)
        let colors = [
            CGColor(srgbRed: 245 / 255, green: 248 / 255, blue: 255 / 255, alpha: 1),
            CGColor(srgbRed: 145 / 255, green: 165 / 255, blue: 215 / 255, alpha: 1),
        ] as CFArray
        let gradient = try #require(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]))
        canvas.context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 300, y: 0), options: [])
        let cardColor = CGColor(srgbRed: 40 / 255, green: 48 / 255, blue: 64 / 255, alpha: 1)
        canvas.fill(PixelRect(x: 20, y: 40, width: 60, height: 80), cardColor)
        canvas.fill(PixelRect(x: 200, y: 40, width: 60, height: 80), cardColor)

        let buffer = canvas.buffer
        for level in EdgeDetector.Sensitivity.allCases {
            let detector = EdgeDetector(buffer: buffer, sensitivity: level)
            let span = try #require(detector.span(at: PixelPoint(x: 140, y: 80)))
            #expect(span.rect == PixelRect(x: 80, y: 0, width: 120, height: 200))
            #expect(detector.object(in: PixelRect(x: 5, y: 20, width: 95, height: 120)) == PixelRect(x: 20, y: 40, width: 60, height: 80))
        }
    }

    /// Catches shadows inflating card bounds or shortening gaps, including white cards defined only by a shadow.
    @Test func looksPastSoftShadowsToTheExactCardEdge() throws {
        func shadowedCard(_ color: CGColor, blur: CGFloat = 16, offsetY: CGFloat = -4, alpha: CGFloat = 0.18) -> PixelBuffer {
            let canvas = Canvas(width: 300, height: 200, background: .white)
            canvas.context.saveGState()
            canvas.context.setShadow(
                offset: CGSize(width: 0, height: offsetY), blur: blur,
                color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: alpha)
            )
            canvas.fill(PixelRect(x: 80, y: 50, width: 120, height: 80), color)
            canvas.context.restoreGState()
            return canvas.buffer
        }

        let blueCard = shadowedCard(.blue)
        for level in [EdgeDetector.Sensitivity.low, .medium] {
            let detector = EdgeDetector(buffer: blueCard, sensitivity: level)
            #expect(detector.span(at: PixelPoint(x: 20, y: 90))?.rect.width == 80)
            #expect(detector.object(in: PixelRect(x: 40, y: 20, width: 200, height: 150)) == PixelRect(x: 80, y: 50, width: 120, height: 80))
            #expect(detector.guidePosition(.vertical, near: PixelPoint(x: 77, y: 90)) == 80)
        }

        // White card on a white page: the shadow ramp is smooth, then jumps back to white right at the card edge.
        let whiteCard = shadowedCard(.white)
        let medium = EdgeDetector(buffer: whiteCard, sensitivity: .medium)
        #expect(medium.span(at: PixelPoint(x: 20, y: 90))?.rect.width == 80)
        #expect(medium.object(in: PixelRect(x: 40, y: 20, width: 200, height: 150)) == PixelRect(x: 80, y: 50, width: 120, height: 80))

        // Tighter shadow still resolves cleanly in medium; high catches the outer shadow slope; low never returns an empty rect.
        let tightShadow = shadowedCard(.white, blur: 8, offsetY: -2, alpha: 0.16)
        #expect(EdgeDetector(buffer: tightShadow, sensitivity: .medium).span(at: PixelPoint(x: 20, y: 90))?.rect.width == 80)
        #expect(EdgeDetector(buffer: tightShadow, sensitivity: .medium).object(in: PixelRect(x: 50, y: 30, width: 180, height: 130)) == PixelRect(x: 80, y: 50, width: 120, height: 80))
        #expect(EdgeDetector(buffer: tightShadow, sensitivity: .low).object(in: PixelRect(x: 50, y: 30, width: 180, height: 130)) == nil)
        #expect(try #require(EdgeDetector(buffer: tightShadow, sensitivity: .high).span(at: PixelPoint(x: 20, y: 90))).rect.width < 80)
    }

    /// Catches missed low-contrast 1 px dividers and checks that sensitivity controls how faint a hairline stops.
    @Test func detectsLowContrastHairlinesBySensitivity() {
        let subtle = Canvas(width: 200, height: 120, background: .white)
        subtle.fill(PixelRect(x: 0, y: 60, width: 200, height: 1), .gray(249 / 255))
        let subtleBuffer = subtle.buffer

        #expect(EdgeDetector(buffer: subtleBuffer, sensitivity: .low).span(at: PixelPoint(x: 100, y: 20))?.rect.height == 120)
        #expect(EdgeDetector(buffer: subtleBuffer, sensitivity: .medium).span(at: PixelPoint(x: 100, y: 20))?.rect.height == 60)
        #expect(EdgeDetector(buffer: subtleBuffer, sensitivity: .medium).guidePosition(.horizontal, near: PixelPoint(x: 100, y: 58)) == 60)
        #expect(EdgeDetector(buffer: subtleBuffer, sensitivity: .high).span(at: PixelPoint(x: 100, y: 20))?.rect.height == 60)

        let faint = Canvas(width: 200, height: 120, background: .white)
        faint.fill(PixelRect(x: 0, y: 60, width: 200, height: 1), .gray(251 / 255))
        let faintBuffer = faint.buffer

        #expect(EdgeDetector(buffer: faintBuffer, sensitivity: .medium).span(at: PixelPoint(x: 100, y: 20))?.rect.height == 120)
        #expect(EdgeDetector(buffer: faintBuffer, sensitivity: .high).span(at: PixelPoint(x: 100, y: 20))?.rect.height == 60)
        #expect(EdgeDetector(buffer: faintBuffer, sensitivity: .high).guidePosition(.horizontal, near: PixelPoint(x: 100, y: 58)) == 60)

        // A partial 1 px subtle hairline inside a selection should still be bounded accurately.
        let partial = Canvas(width: 200, height: 120, background: .white)
        partial.fill(PixelRect(x: 20, y: 60, width: 60, height: 1), .gray(249 / 255))
        #expect(EdgeDetector(buffer: partial.buffer, sensitivity: .medium).object(in: PixelRect(x: 0, y: 20, width: 200, height: 80)) == PixelRect(x: 20, y: 60, width: 60, height: 1))
    }

    /// Catches missed near-white light-mode cards and near-black dark-mode cards with 6–8 levels of contrast.
    @Test func detectsCardsOnNearWhiteAndNearBlackPages() {
        let nearWhite = Canvas(width: 200, height: 160, background: CGColor(srgbRed: 249 / 255, green: 249 / 255, blue: 251 / 255, alpha: 1))
        nearWhite.fill(PixelRect(x: 40, y: 30, width: 120, height: 80), .white)
        let nearWhiteBuffer = nearWhite.buffer

        #expect(EdgeDetector(buffer: nearWhiteBuffer, sensitivity: .low).object(in: PixelRect(x: 20, y: 15, width: 160, height: 120)) == nil)
        #expect(EdgeDetector(buffer: nearWhiteBuffer, sensitivity: .medium).span(at: PixelPoint(x: 15, y: 70))?.rect.width == 40)
        #expect(EdgeDetector(buffer: nearWhiteBuffer, sensitivity: .medium).object(in: PixelRect(x: 20, y: 15, width: 160, height: 120)) == PixelRect(x: 40, y: 30, width: 120, height: 80))

        for cardLevel in [36.0, 34.0] {
            let bg = CGColor(srgbRed: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
            let card = CGColor(srgbRed: cardLevel / 255, green: cardLevel / 255, blue: (cardLevel + 2) / 255, alpha: 1)
            let nearBlack = Canvas(width: 200, height: 160, background: bg)
            nearBlack.fill(PixelRect(x: 40, y: 30, width: 120, height: 80), card)
            let buffer = nearBlack.buffer

            #expect(EdgeDetector(buffer: buffer, sensitivity: .low).span(at: PixelPoint(x: 15, y: 70))?.rect.width == 200)
            #expect(EdgeDetector(buffer: buffer, sensitivity: .medium).span(at: PixelPoint(x: 15, y: 70))?.rect.width == 40)
            #expect(EdgeDetector(buffer: buffer, sensitivity: .medium).object(in: PixelRect(x: 20, y: 15, width: 160, height: 120)) == PixelRect(x: 40, y: 30, width: 120, height: 80))
        }
    }

    /// Catches antialiased text clipping and verifies low sensitivity skips LCD subpixel colour fringes.
    @Test func handlesAntialiasedAndSubpixelText() throws {
        let aaCanvas = Canvas(width: 200, height: 60, background: .white)
        aaCanvas.write("Settings", x: 30, y: 18, size: 13, .gray(0.3))
        let aaBounds = try #require(EdgeDetector(buffer: aaCanvas.buffer, sensitivity: .medium).object(in: PixelRect(x: 20, y: 10, width: 100, height: 40)))
        #expect(aaBounds.x == 30)
        #expect(aaBounds.width >= 45 && aaBounds.width <= 55)
        #expect(aaBounds.height >= 10 && aaBounds.height <= 16)

        // Two dark stems at x = 40..42 and x = 58..60 with 1 px RGB subpixel fringes at x = 39 and x = 61.
        let width = 120, height = 60
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func set(_ x: Int, _ y: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8) {
            let i = (y * width + x) * 4
            bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b; bytes[i + 3] = 255
        }
        for y in 16 ..< 44 {
            set(39, y, 225, 240, 255)
            for x in 40 ... 42 { set(x, y, 35, 35, 35) }
            set(43, y, 255, 238, 220)
            set(57, y, 225, 240, 255)
            for x in 58 ... 60 { set(x, y, 35, 35, 35) }
            set(61, y, 255, 238, 220)
        }
        for x in 40 ... 60 { set(x, 29, 35, 35, 35); set(x, 30, 35, 35, 35) }
        let subpixel = PixelBuffer(width: width, height: height, bytes: bytes)

        // Low sensitivity ignores faint colour fringes and locks onto the dark glyph stems.
        let low = EdgeDetector(buffer: subpixel, sensitivity: .low)
        #expect(low.span(at: PixelPoint(x: 20, y: 30))?.rect.width == 40)
        #expect(low.object(in: PixelRect(x: 20, y: 5, width: 60, height: 50)) == PixelRect(x: 40, y: 16, width: 21, height: 28))
        // High sensitivity stops at the outer subpixel fringe.
        let high = EdgeDetector(buffer: subpixel, sensitivity: .high)
        #expect(high.span(at: PixelPoint(x: 20, y: 30))?.rect.width == 39)
        #expect(high.object(in: PixelRect(x: 20, y: 5, width: 60, height: 50)) == PixelRect(x: 39, y: 16, width: 23, height: 28))
    }

    /// Catches rounded corners with antialiased arcs or soft shadows distorting the bounding rectangle.
    @Test func measuresRoundedCardsAccurately() {
        let bg = CGColor(srgbRed: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
        let canvas = Canvas(width: 240, height: 160, background: bg)
        canvas.context.saveGState()
        canvas.context.setShadow(
            offset: CGSize(width: 0, height: -3), blur: 12,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.14)
        )
        let rect = CGRect(x: 50, y: 160 - 110, width: 140, height: 60)
        canvas.context.addPath(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
        canvas.context.setFillColor(.white)
        canvas.context.fillPath()
        canvas.context.restoreGState()

        let buffer = canvas.buffer
        for level in [EdgeDetector.Sensitivity.low, .medium] {
            let detector = EdgeDetector(buffer: buffer, sensitivity: level)
            #expect(detector.span(at: PixelPoint(x: 15, y: 80))?.rect.width == 50)
            #expect(detector.object(in: PixelRect(x: 20, y: 20, width: 200, height: 120)) == PixelRect(x: 50, y: 50, width: 140, height: 60))
        }
    }

    /// Catches neighbourhood blurring that would corrupt spans started on a 1 px line or on a card's edge pixel.
    @Test func preservesExactMeasuresWhenPointingAtAThinLineOrEdge() {
        let width = 200, height = 120
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func set(_ x: Int, _ y: Int, _ v: UInt8) {
            let i = (y * width + x) * 4
            bytes[i] = v; bytes[i + 1] = v; bytes[i + 2] = v; bytes[i + 3] = 255
        }
        for y in 0 ..< height { set(40, y, 190) }
        for y in 20 ..< 100 {
            set(99, y, 165)
            for x in 100 ..< 160 { set(x, y, 40) }
        }
        let buffer = PixelBuffer(width: width, height: height, bytes: bytes)
        for level in EdgeDetector.Sensitivity.allCases {
            let detector = EdgeDetector(buffer: buffer, sensitivity: level)
            #expect(detector.span(at: PixelPoint(x: 40, y: 60))?.rect == PixelRect(x: 40, y: 0, width: 1, height: 120))
            #expect(detector.span(at: PixelPoint(x: 100, y: 60))?.rect == PixelRect(x: 100, y: 20, width: 60, height: 80))
            #expect(detector.span(at: PixelPoint(x: 99, y: 60))?.rect == PixelRect(x: 99, y: 20, width: 1, height: 80))
        }
    }

    /// Catches random 1–3 level channel noise breaking spans or inflating object bounds.
    @Test func ignoresFaintChannelNoise() {
        func noisyBuffer(amplitude: Int, cardBase: Int) -> PixelBuffer {
            let width = 200, height = 160
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            var state: UInt64 = 0x1234_5678_9ABC_DEF0
            func nextNoise() -> Int {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Int((state >> 33) % UInt64(amplitude * 2 + 1)) - amplitude
            }
            for y in 0 ..< height {
                for x in 0 ..< width {
                    let base = (60 ..< 140).contains(x) && (40 ..< 120).contains(y) ? cardBase : 240
                    let i = (y * width + x) * 4
                    bytes[i] = UInt8(clamping: base + nextNoise())
                    bytes[i + 1] = UInt8(clamping: base + nextNoise())
                    bytes[i + 2] = UInt8(clamping: base + nextNoise())
                    bytes[i + 3] = 255
                }
            }
            return PixelBuffer(width: width, height: height, bytes: bytes)
        }

        let strongNoise = noisyBuffer(amplitude: 3, cardBase: 180)
        for level in [EdgeDetector.Sensitivity.low, .medium] {
            let detector = EdgeDetector(buffer: strongNoise, sensitivity: level)
            #expect(detector.span(at: PixelPoint(x: 20, y: 80))?.rect.width == 60)
            #expect(detector.object(in: PixelRect(x: 30, y: 20, width: 140, height: 120)) == PixelRect(x: 60, y: 40, width: 80, height: 80))
        }

        let mildNoise = noisyBuffer(amplitude: 2, cardBase: 220)
        for level in [EdgeDetector.Sensitivity.medium, .high] {
            let detector = EdgeDetector(buffer: mildNoise, sensitivity: level)
            #expect(detector.span(at: PixelPoint(x: 20, y: 80))?.rect.width == 60)
            #expect(detector.object(in: PixelRect(x: 30, y: 20, width: 140, height: 120)) == PixelRect(x: 60, y: 40, width: 80, height: 80))
        }
    }

    /// Catches blurred wallpaper colour clouds inside a translucent sidebar causing false edges.
    @Test func measuresInsideATranslucentSidebarOverWallpaper() {
        let width = 300, height = 200
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let i = (y * width + x) * 4
                if x < 180 {
                    let dx = Double(x) / 180.0 * .pi
                    let dy = Double(y) / 200.0 * .pi
                    let dither = (x ^ y) & 1
                    bytes[i] = UInt8(clamping: Int((226 + 14 * cos(dx) + 8 * sin(dy)).rounded()) + dither)
                    bytes[i + 1] = UInt8(clamping: Int((228 + 10 * sin(dx * 1.2) + 8 * cos(dy)).rounded()) + dither)
                    bytes[i + 2] = UInt8(clamping: Int((236 + 10 * cos(dx + dy)).rounded()))
                } else if x == 180 {
                    bytes[i] = 195; bytes[i + 1] = 195; bytes[i + 2] = 200
                }
                bytes[i + 3] = 255
            }
        }
        for y in 50 ..< 70 {
            for x in 24 ..< 44 {
                let i = (y * width + x) * 4
                bytes[i] = 50; bytes[i + 1] = 55; bytes[i + 2] = 65
            }
        }
        let sidebar = PixelBuffer(width: width, height: height, bytes: bytes)
        for level in EdgeDetector.Sensitivity.allCases {
            let detector = EdgeDetector(buffer: sidebar, sensitivity: level)
            #expect(detector.span(at: PixelPoint(x: 100, y: 60))?.rect == PixelRect(x: 44, y: 0, width: 136, height: 200))
            #expect(detector.object(in: PixelRect(x: 10, y: 36, width: 50, height: 50)) == PixelRect(x: 24, y: 50, width: 20, height: 20))
        }
    }

    /// Catches `object(in:)` failing to shrink when the selection's top-left corner lands on the object or a mark.
    @Test func shrinksSelectionsWhoseFirstCornerIsNotOnTheBackground() {
        let canvas = Canvas(width: 240, height: 160, background: .white)
        canvas.fill(PixelRect(x: 60, y: 40, width: 100, height: 80), .blue)
        let buffer = canvas.buffer
        for level in EdgeDetector.Sensitivity.allCases {
            let detector = EdgeDetector(buffer: buffer, sensitivity: level)
            #expect(detector.object(in: PixelRect(x: 60, y: 40, width: 130, height: 110)) == PixelRect(x: 60, y: 40, width: 100, height: 80))
        }

        let withStrayMark = Canvas(width: 240, height: 160, background: .white)
        withStrayMark.fill(PixelRect(x: 60, y: 40, width: 100, height: 80), .blue)
        withStrayMark.fill(PixelRect(x: 40, y: 25, width: 2, height: 2), .gray(0.3))
        for level in EdgeDetector.Sensitivity.allCases {
            let detector = EdgeDetector(buffer: withStrayMark.buffer, sensitivity: level)
            #expect(detector.object(in: PixelRect(x: 40, y: 25, width: 140, height: 115)) == PixelRect(x: 40, y: 25, width: 120, height: 95))
        }
    }
}
