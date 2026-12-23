import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import PixelKit

struct MovieZoomTests {
    private let whole = CGRect(x: 0, y: 0, width: 1000, height: 500)

    private func path(_ zooms: [MovieZoom], in whole: CGRect? = nil, pointer: PointerTrack? = nil) -> ZoomPath {
        ZoomPath(zooms, in: whole ?? self.whole, of: self.whole.size, pointer: pointer)
    }

    @Test func aZoomGoesThereAndComesBackWithoutLeavingThePicture() {
        var zoom = MovieZoom(start: 2, end: 6)
        zoom.center = CGPoint(x: 990, y: 250)
        let path = path([zoom])
        #expect(path.view(at: 1.9) == whole && path.view(at: 6) == whole)
        #expect(path.view(at: 4) == CGRect(x: 500, y: 125, width: 500, height: 250))
        // Not a single jump on the way, at sixty pictures a second.
        let widths = stride(from: 1.5, through: 6.5, by: 1.0 / 60).map { path.view(at: $0).width }
        #expect(zip(widths, widths.dropFirst()).allSatisfy { abs($0 - $1) < 20 })
        #expect(stride(from: 2.0, to: 6, by: 0.05).allSatisfy { whole.contains(path.view(at: $0)) })
    }

    @Test func aZoomInsideACropKeepsItsShape() {
        var zoom = MovieZoom(start: 0, end: 4)
        zoom.center = .zero
        let crop = CGRect(x: 300, y: 100, width: 200, height: 400)
        #expect(path([zoom], in: crop).view(at: 2) == CGRect(x: 300, y: 100, width: 100, height: 200))
    }

    @Test func oneZoomLeadsStraightToTheNext() {
        var (first, second) = (MovieZoom(start: 0, end: 3), MovieZoom(start: 3, end: 6))
        (first.center, second.center) = (CGPoint(x: 250, y: 125), CGPoint(x: 750, y: 375))
        let path = path([first, second])
        #expect(stride(from: 1.0, through: 5, by: 0.05).allSatisfy { path.view(at: $0).width < 501 })
        #expect(path.view(at: 2.99).minX == 0 && path.view(at: 4).minX == 500)
    }

    @Test func thePictureFollowsThePointerButNotEveryMove() {
        var pointer = PointerTrack()
        pointer.note(CGPoint(x: 0.5, y: 0.5), at: 0)
        for step in 0 ... 100 { pointer.note(CGPoint(x: 0.5 + 0.0005 * Double(step), y: 0.5), at: 2 + Double(step) / 100) }
        pointer.note(CGPoint(x: 0.9, y: 0.5), at: 4)
        let path = path([MovieZoom(start: 0, end: 8)], pointer: pointer)
        #expect(path.view(at: 1.5) == path.view(at: 3.5))
        let later = path.view(at: 6)
        #expect(later.minX > 400 && later.contains(CGPoint(x: 900, y: 250)))
        #expect(path.view(at: 4.05).minX < path.view(at: 4.3).minX)
    }

    @Test func clicksThatBelongTogetherShareAZoom() {
        var pointer = PointerTrack()
        for time in [5.0, 6, 8.5, 20] { pointer.note(CGPoint(x: 0.1, y: 0.1), clicked: true, at: time) }
        pointer.note(CGPoint(x: 1.4, y: 0.1), clicked: true, at: 12)
        let zooms = pointer.zooms(duration: 20.5)
        #expect(zooms.count == 2)
        #expect(zooms[0].start < 5 - MovieZoom.ramp && zooms[0].end > 8.5 + MovieZoom.ramp)
        #expect(zooms[1].end == 20.5)
    }

    @Test func zoomsNeverOverlap() throws {
        var look = MovieLook()
        let ids = [look.addZoom(at: 1, duration: 10), look.addZoom(at: 6, duration: 10)]
        let (first, second) = try (#require(ids[0]), #require(ids[1]))
        #expect(look.zooms.map(\.start) == [1, 6])
        #expect(look.room(forZoomAt: 7, duration: 10) == nil)
        look.moveZoom(first, to: 9, duration: 10)
        #expect(look.zooms.map(\.end) == [6, 9])
        look.endZoom(second, at: 20, duration: 10)
        look.startZoom(second, at: 2)
        #expect(look.zooms.map(\.start) == [3, 6] && look.zooms[1].end == 10)
        // Half a second is left at the start, which is not enough.
        look.startZoom(first, at: 0.5)
        #expect(look.room(forZoomAt: 0.1, duration: 10) == nil)
    }

    @Test func theFinishedPictureComesCloserAtTheRightMoment() throws {
        let canvas = Canvas(width: 200, height: 100)
        canvas.fill(PixelRect(x: 150, y: 50, width: 50, height: 50), .blue)
        var look = MovieLook()
        let id = look.addZoom(at: 4, duration: 10)
        try look.changeZoom(#require(id)) { $0.center = CGPoint(x: 200, y: 100); $0.scale = 4 }
        // Played twice as fast, the moment four seconds in comes after two.
        let frame = MovieFrame(look, width: 200, height: 100, scale: 1, poster: canvas.image) { $0 * 2 }
        func corner(at time: TimeInterval) throws -> [UInt8] {
            let picture = frame.paint(CIImage(cgImage: canvas.image), camera: nil, at: time)
            let image = try #require(CIContext().createCGImage(picture, from: CGRect(origin: .zero, size: frame.size)))
            return try #require(PixelBuffer(image)).color(3, 3)
        }
        #expect(try corner(at: 1.9) == [255, 255, 255, 255])
        #expect(try corner(at: 2.7) == [26, 102, 242, 255])
    }
}
