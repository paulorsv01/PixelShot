import CoreGraphics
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

    @Test func guidesSnapToANearbyEdgeOnly() {
        let detector = cards()
        #expect(detector.guidePosition(.vertical, near: PixelPoint(x: 23, y: 60)) == 20)
        #expect(detector.guidePosition(.vertical, near: PixelPoint(x: 60, y: 60)) == 60)
        #expect(detector.guidePosition(.horizontal, near: PixelPoint(x: 60, y: 117)) == 120)
    }
}
