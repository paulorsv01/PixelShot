import CoreGraphics
import Testing
@testable import PixelKit

struct JoinedPictureTests {
    /// A number measured on a picture is wrong when joining it with a larger one changes its size.
    @Test(arguments: [false, true])
    func everyPictureKeepsItsPixels(isStacked: Bool) throws {
        let small = Canvas(width: 20, height: 10, background: .blue)
        let large = Canvas(width: 50, height: 40, background: .gray(0.5))
        let joined = JoinedPicture([small.image, large.image], isStacked: isStacked, spacing: 6)
        let size = isStacked ? CGSize(width: 50, height: 56) : CGSize(width: 76, height: 40)
        let image = try #require(joined.render())
        #expect(CGSize(width: image.width, height: image.height) == size)
        let result = try #require(PixelBuffer(image))
        for (frame, original) in zip(joined.frames, [small, large]) {
            for (x, y) in [(0, 0), (frame.width - 1, 0), (0, frame.height - 1), (frame.width - 1, frame.height - 1)] {
                #expect(result.color(frame.x + x, frame.y + y) == original.buffer.color(x, y))
            }
        }
        let gap = isStacked ? result.color(5, 13) : result.color(23, 5)
        #expect(gap == [0, 0, 0, 0])
    }

    @Test func nothingCannotBeJoined() {
        #expect(JoinedPicture([], isStacked: false, spacing: 8).render() == nil)
    }
}
