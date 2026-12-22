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

    /// One rectangle around everything says nothing when a button at the top and a label at the bottom changed.
    @Test func thingsFarApartAreSeparateAndLettersAreNot() throws {
        let before = Canvas(width: 400, height: 300)
        let after = Canvas(width: 400, height: 300)
        for x in stride(from: 20, to: 80, by: 10) { after.fill(PixelRect(x: x, y: 20, width: 6, height: 12), .blue) }
        after.fill(PixelRect(x: 300, y: 25, width: 30, height: 10), .blue)
        after.fill(PixelRect(x: 60, y: 200, width: 200, height: 50), .blue)
        let comparison = try #require(ImageComparison(before.buffer, after.buffer))
        #expect(comparison.regions == [
            PixelRect(x: 20, y: 20, width: 56, height: 12), PixelRect(x: 300, y: 25, width: 30, height: 10),
            PixelRect(x: 60, y: 200, width: 200, height: 50),
        ])
        #expect(comparison.bounds == PixelRect(x: 20, y: 20, width: 310, height: 230))
    }

    @Test func imagesOfDifferentSizesCannotBeCompared() {
        #expect(ImageComparison(Canvas(width: 10, height: 10).buffer, Canvas(width: 10, height: 11).buffer) == nil)
    }
}
