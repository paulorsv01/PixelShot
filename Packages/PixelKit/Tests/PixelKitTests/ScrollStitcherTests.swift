import CoreGraphics
import Testing
@testable import PixelKit

struct ScrollStitcherTests {
    /// Lines of "text" separated by blank rows. Two rows look the same only when they share a seed.
    private func page(height: Int, seed: (Int) -> Int = { $0 }) -> PixelBuffer {
        let canvas = Canvas(width: 120, height: height)
        for row in 0 ..< height where row % 10 < 6 {
            var state = UInt64(seed(row) + 1) &* 0x9E37_79B9_7F4A_7C15
            for column in 0 ..< 16 {
                state = state ^ (state >> 29) &* 0xBF58_476D_1CE4_E5B9
                if state & 1 == 1 { canvas.fill(PixelRect(x: 6 + column * 5, y: row, width: 5, height: 1), .gray(0.2)) }
            }
        }
        return canvas.buffer
    }

    private func frame(_ page: PixelBuffer, at top: Int, height: Int = 200, header: Int = 0, footer: Int = 0) -> CGImage {
        let canvas = Canvas(width: page.width, height: height)
        let visible = page.makeImage(colorSpace: nil)!.cropping(to: CGRect(x: 0, y: top, width: page.width, height: height))!
        canvas.context.draw(visible, in: CGRect(x: 0, y: 0, width: page.width, height: height))
        canvas.fill(PixelRect(x: 0, y: 0, width: page.width, height: header), .blue)
        canvas.fill(PixelRect(x: 0, y: height - footer, width: page.width, height: footer), .gray(0.5))
        return canvas.image
    }

    @Test func rebuildsThePageFromOverlappingFrames() throws {
        let page = page(height: 600)
        var stitcher = try #require(ScrollStitcher(frame(page, at: 0)))
        for top in [40, 41, 130, 260, 400] { #expect(stitcher.add(frame(page, at: top)) != .lost) }
        let result = try #require(stitcher.makeImage().flatMap(PixelBuffer.init))
        #expect(result.height == 600)
        #expect(result.bytes == page.bytes)
        #expect(stitcher.tail(rows: 300, maxPixels: 300)?.height == 300)
    }

    @Test func barsThatStayInPlaceAppearOnlyOnce() throws {
        let page = page(height: 600)
        var stitcher = try #require(ScrollStitcher(frame(page, at: 0, header: 24, footer: 30)))
        for top in [15, 90, 180, 300, 400] { _ = stitcher.add(frame(page, at: top, header: 24, footer: 30)) }
        let result = try #require(stitcher.makeImage().flatMap(PixelBuffer.init))
        try #require(result.height == 600)
        let start = 24 * 120 * 4
        let end = 570 * 120 * 4
        #expect(result.bytes[start ..< end] == page.bytes[start ..< end])
    }

    @Test func refusesAJumpAndContinuesAfterGoingBack() throws {
        let page = page(height: 900)
        var stitcher = try #require(ScrollStitcher(frame(page, at: 0)))
        #expect(stitcher.add(frame(page, at: 500)) == .lost)
        #expect(stitcher.height == 200)
        #expect(stitcher.add(frame(page, at: 100)) == .appended(rows: 100))
        #expect(stitcher.makeImage()?.height == 300)
    }

    @Test func scrollingBackAddsNothing() throws {
        let page = page(height: 600)
        var stitcher = try #require(ScrollStitcher(frame(page, at: 100)))
        #expect(stitcher.add(frame(page, at: 40)) == .unchanged)
        #expect(stitcher.add(frame(page, at: 100)) == .unchanged)
        #expect(stitcher.add(frame(page, at: 150)) == .appended(rows: 50))
    }

    /// The pointer highlights what it passes over and a caret blinks. Neither means that the page moved.
    @Test func changesInPlaceAreNotTakenForAJump() throws {
        let page = page(height: 600)
        func highlighted(_ y: Int, at top: Int) -> CGImage {
            let canvas = Canvas(width: page.width, height: page.height)
            canvas.context.draw(page.makeImage(colorSpace: nil)!, in: CGRect(x: 0, y: 0, width: page.width, height: page.height))
            canvas.fill(PixelRect(x: 0, y: y, width: 6, height: 20), .blue)
            return frame(canvas.buffer, at: top)
        }
        var stitcher = try #require(ScrollStitcher(frame(page, at: 0)))
        #expect(stitcher.add(highlighted(60, at: 0)) == .unchanged)
        #expect(stitcher.add(highlighted(120, at: 0)) == .unchanged)
        #expect(stitcher.add(highlighted(120, at: 50)) == .appended(rows: 50))
    }

    /// Inside a plain block every row is the same, so only its edges tell how far it moved.
    @Test func joinsPagesMadeOfPlainBlocks() throws {
        let canvas = Canvas(width: 120, height: 600)
        for block in 0 ..< 20 {
            canvas.fill(PixelRect(x: 6, y: block * 30, width: 20 + block * 37 % 70, height: 7 + block * 5 % 12), .gray(0.3))
        }
        var stitcher = try #require(ScrollStitcher(frame(canvas.buffer, at: 0)))
        for top in [3, 45, 110, 180, 240, 310, 370, 400] {
            guard case .appended = stitcher.add(frame(canvas.buffer, at: top)) else { Issue.record("Refused \(top)"); return }
        }
        #expect(stitcher.makeImage().flatMap(PixelBuffer.init)?.bytes == canvas.buffer.bytes)
    }

    @Test func identicalRowsAreNotGuessed() throws {
        let page = page(height: 600) { $0 % 30 }
        var stitcher = try #require(ScrollStitcher(frame(page, at: 0)))
        #expect(stitcher.add(frame(page, at: 20)) == .ambiguous)
        #expect(stitcher.height == 200)
    }

    /// What was undone must neither stay below the page nor get in the way of what comes next.
    @Test func goesOnFromAnEarlierMoment() throws {
        let page = page(height: 700)
        var stitcher = try #require(ScrollStitcher(frame(page, at: 0)))
        #expect(stitcher.add(frame(page, at: 100)) == .appended(rows: 100))
        let earlier = stitcher.checkpoint
        #expect(stitcher.add(frame(page, at: 220)) == .appended(rows: 120))
        #expect(stitcher.add(frame(page, at: 340)) == .appended(rows: 120))

        stitcher.restore(earlier)
        let shorter = try #require(stitcher.makeImage().flatMap(PixelBuffer.init))
        #expect(shorter.bytes == Array(page.bytes[0 ..< 300 * page.width * 4]))

        for position in [200, 300, 400, 500] { #expect(stitcher.add(frame(page, at: position)) == .appended(rows: 100)) }
        #expect(try #require(stitcher.makeImage().flatMap(PixelBuffer.init)).bytes == page.bytes)
    }
}
