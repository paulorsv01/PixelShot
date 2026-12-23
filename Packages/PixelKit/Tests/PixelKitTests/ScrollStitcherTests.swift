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
        var stitcher = try #require(ScrollStitcher(frame(page, at: 0)))
        for top in [60, 120, 180, 240, 300] { #expect(stitcher.add(frame(page, at: top)) == .appended(rows: 60)) }
        for top in [260, 230, 280, 300] { #expect(stitcher.add(frame(page, at: top)) == .unchanged) }
        #expect(stitcher.add(frame(page, at: 350)) == .appended(rows: 50))
        #expect(stitcher.height == 550)
    }

    /// Whoever starts in the middle, or goes a bit too far up before reading on, gets both ends. The bars of the first frame
    /// must not stay between them.
    @Test func growsAtBothEnds() throws {
        let page = page(height: 900)
        func frame(_ top: Int) -> CGImage { self.frame(page, at: top, header: 24, footer: 30) }
        var stitcher = try #require(ScrollStitcher(frame(300)))
        for (top, rows) in [(240, 60), (330, 30), (420, 90), (500, 80)] { #expect(stitcher.add(frame(top)) == .appended(rows: rows), "\(top)") }
        #expect(!stitcher.growsUp)
        for top in [420, 300] { _ = stitcher.add(frame(top)) }
        #expect(stitcher.height == 460)
        #expect(stitcher.add(frame(180)) == .appended(rows: 60))
        #expect(stitcher.growsUp)
        let result = try #require(stitcher.makeImage().flatMap(PixelBuffer.init))
        try #require(result.height == 520)
        let row = page.width * 4
        #expect(result.bytes[24 * row ..< 490 * row] == page.bytes[204 * row ..< 670 * row])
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

    /// The icons of a list are all alike, so the light under the pointer looks like something that moved from one to the next.
    @Test func theLightedRowOfAListIsNotTakenForAJump() throws {
        let text = page(height: 400).makeImage(colorSpace: nil)!
        func list(lit: Int) -> CGImage {
            let canvas = Canvas(width: 400, height: 400)
            for row in 0 ..< 10 {
                if row == lit { canvas.fill(PixelRect(x: 0, y: row * 40, width: 400, height: 40), .gray(0.8)) }
                for part in 0 ..< 10 { canvas.fill(PixelRect(x: 36, y: row * 40 + 8 + part * 2, width: 6 + part * 2, height: 1), .blue) }
                let line = text.cropping(to: CGRect(x: 6, y: row * 40, width: 80, height: 20))!
                canvas.context.setBlendMode(.multiply)
                canvas.draw(line, in: PixelRect(x: 80, y: row * 40 + 10, width: 80, height: 20))
                canvas.context.setBlendMode(.normal)
            }
            return canvas.image
        }
        var stitcher = try #require(ScrollStitcher(list(lit: 2)))
        for lit in [3, 5, 4, 9] { #expect(stitcher.add(list(lit: lit)) == .unchanged) }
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

    // MARK: - Chats

    private static let chat = (width: 420, frame: 400, header: 30, footer: 40)

    /// Bubbles with words in them, alternating sides, and nothing in between.
    private func bubbles(height: Int) -> (canvas: Canvas, boxes: [PixelRect]) {
        let canvas = Canvas(width: Self.chat.width, height: height)
        let words = page(height: height)
        let picture = words.makeImage(colorSpace: nil)!
        var boxes: [PixelRect] = []
        for (index, y) in stride(from: 12, to: height - 60, by: 58).enumerated() {
            let box = PixelRect(x: index % 2 == 0 ? 100 : 230, y: y, width: 170, height: 34 + index * 7 % 15)
            boxes.append(box)
            canvas.fill(box, .gray(0.95))
            canvas.context.draw(
                picture.cropping(to: CGRect(x: 0, y: box.y, width: 120, height: box.height))!,
                in: CGRect(x: box.x + 20, y: height - box.maxY, width: 120, height: box.height)
            )
        }
        return (canvas, boxes)
    }

    enum Wallpaper: CaseIterable {
        case unique, repeating
        /// The last bit of its colors is another one in each frame, which the eye doesn't see.
        case unsteady
    }

    /// What such an app shows: a wallpaper and a list at the side that stay, bars over both, and the bubbles that move.
    private func chatFrame(_ chat: (canvas: Canvas, boxes: [PixelRect]), at top: Int, over wallpaper: Wallpaper = .unique) -> CGImage {
        let size = Self.chat
        let canvas = Canvas(width: size.width, height: size.frame)
        for y in 0 ..< size.frame / 4 {
            for x in 0 ..< size.width / 4 {
                let row = wallpaper == .repeating ? y % 20 : y
                let shade = Double((x &* 7919 ^ row &* 104_729 ^ (x &* row &* 31)) & 15) / 100
                let unsteady = wallpaper == .unsteady && (x &* 31 ^ y &* 17 ^ top) & 3 == 0 ? 1.0 / 255 : 0
                canvas.fill(PixelRect(x: x * 4, y: y * 4, width: 4, height: 4), .gray(0.6 + shade + unsteady))
            }
        }
        let picture = chat.canvas.image
        for box in chat.boxes {
            guard let shown = PixelRect(x: box.x, y: box.y - top, width: box.width, height: box.height)
                .intersection(PixelRect(x: 0, y: 0, width: size.width, height: size.frame)) else { continue }
            let part = picture.cropping(to: CGRect(x: shown.x, y: shown.y + top, width: shown.width, height: shown.height))!
            canvas.context.draw(part, in: CGRect(x: shown.x, y: size.frame - shown.maxY, width: shown.width, height: shown.height))
        }
        for row in 0 ..< 12 { canvas.fill(PixelRect(x: 10, y: 40 + row * 28, width: 30 + row * 17 % 40, height: 10), .gray(0.1)) }
        canvas.fill(PixelRect(x: 0, y: 0, width: size.width, height: size.header), .blue)
        canvas.fill(PixelRect(x: 0, y: size.frame - size.footer, width: size.width, height: size.footer), .gray(0.5))
        return canvas.image
    }

    /// No row of a chat is ever the same again, since its wallpaper stays while the messages pass over it.
    @Test(arguments: Wallpaper.allCases, [false, true])
    func joinsMessagesThatPassOverAWallpaper(_ wallpaper: Wallpaper, goingUp: Bool) throws {
        let chat = bubbles(height: 1600)
        let last = 1600 - Self.chat.frame
        let stops = Array(stride(from: 0, through: last, by: 40))
        let tops = goingUp ? stops.reversed() : stops
        var stitcher = try #require(ScrollStitcher(chatFrame(chat, at: tops[0], over: wallpaper)))
        for (index, top) in tops.enumerated().dropFirst() {
            #expect(stitcher.add(chatFrame(chat, at: top, over: wallpaper)) == .appended(rows: 40), "\(top)")
            #expect(stitcher.height == Self.chat.frame + index * 40)
        }
        #expect(stitcher.growsUp == goingUp)
        let result = try #require(stitcher.makeImage().flatMap(PixelBuffer.init))
        try #require(result.height == 1600)
        let page = chat.canvas.buffer
        // The bars cover the first and the last ones.
        for box in chat.boxes where box.y > Self.chat.header && box.maxY < 1600 - Self.chat.footer {
            let isWhole = (box.y ..< box.maxY).allSatisfy { y in
                let start = (y * page.width + box.x) * 4, end = start + box.width * 4
                return result.bytes[start ..< end] == page.bytes[start ..< end]
            }
            #expect(isWhole, "\(box)")
        }
    }

    /// Only the messages say that they went too far, because the rest stays where it is.
    @Test func aChatThatJumpsIsRefused() throws {
        let chat = bubbles(height: 2400)
        var stitcher = try #require(ScrollStitcher(chatFrame(chat, at: 2000)))
        #expect(stitcher.add(chatFrame(chat, at: 1000)) == .lost)
        #expect(stitcher.add(chatFrame(chat, at: 1900)) == .appended(rows: 100))
    }

    @Test func aPageGrowsUpwardsToo() throws {
        let page = page(height: 900)
        var stitcher = try #require(ScrollStitcher(frame(page, at: 700)))
        for top in [640, 500, 360, 200, 90, 0] { #expect(stitcher.add(frame(page, at: top)) != .lost) }
        #expect(stitcher.makeImage().flatMap(PixelBuffer.init)?.bytes == page.bytes)
        #expect(stitcher.tail(rows: 300, maxPixels: 300)?.height == 300)
    }
}
