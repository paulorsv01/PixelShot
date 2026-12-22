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
