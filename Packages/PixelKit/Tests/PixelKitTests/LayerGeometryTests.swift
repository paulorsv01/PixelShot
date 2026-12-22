import CoreGraphics
import Testing
@testable import PixelKit

struct LayerGeometryTests {
    private let renderer = ShotRenderer(scale: 1)
    private let canvas = CGRect(x: 0, y: 0, width: 200, height: 100)

    @Test func croppingKeepsOnlyTouchingLayersInTheNewCoordinates() {
        let layers = [
            Layer(content: .distance(from: CGPoint(x: 40, y: 30), to: CGPoint(x: 60, y: 30))),
            Layer(content: .bounds(PixelRect(x: 150, y: 10, width: 20, height: 20))),
            Layer(content: .guide(.vertical, position: 50)),
            Layer(content: .guide(.horizontal, position: 90)),
        ]
        let kept = layers.cropped(to: PixelRect(x: 30, y: 20, width: 50, height: 40), renderer: renderer, canvas: canvas)
        #expect(kept.map(\.content) == [
            .distance(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 30, y: 10)),
            .guide(.vertical, position: 20),
        ])
    }

    @Test func aDistanceStaysOnItsAxisWhenAnEndMoves() {
        let layer = Layer(content: .distance(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 50, y: 20)))
        let moved = layer.movingHandle(1, to: CGPoint(x: 80.4, y: 55))
        #expect(moved.content == .distance(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 80, y: 20)))
    }

    @Test func anOutlineIsPickedByItsLineAndNotByItsInside() {
        var layer = Layer(content: .rectangle(CGRect(x: 20, y: 20, width: 100, height: 60)))
        func picks(_ x: CGFloat, _ y: CGFloat) -> Bool {
            layer.contains(CGPoint(x: x, y: y), slop: 4, renderer: renderer, canvas: canvas)
        }
        #expect(picks(20, 50))
        #expect(!picks(70, 50))
        layer.style.isFilled = true
        #expect(picks(70, 50))
    }
}
