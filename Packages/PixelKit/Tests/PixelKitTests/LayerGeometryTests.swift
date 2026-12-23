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
        let moved = layer.movingHandle(1, to: CGPoint(x: 80.4, y: 55), renderer: renderer)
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

    /// A picture never grows to fit its words, so a long text has to break inside the width it was given.
    @Test func aTextWithAWidthGrowsDownwardsAndNotSideways() {
        let origin = CGPoint(x: 10, y: 10)
        let words = "Words that need more than a single line to fit"
        let free = renderer.textFrame(words, origin: origin, style: Layer.Style())
        let narrow = renderer.textFrame(words, origin: origin, style: Layer.Style(), width: 150)
        #expect(free.width > 150)
        #expect(narrow.width == 150)
        #expect(narrow.height >= free.height * 3)
    }

    /// An arrow that stays behind points at nothing.
    @Test(arguments: [Layer.Content.rectangle(CGRect(x: 100, y: 20, width: 40, height: 40)), .ellipse(CGRect(x: 100, y: 20, width: 40, height: 40))])
    func anArrowFollowsWhatItPointsAt(content: Layer.Content) throws {
        let target = Layer(content: content)
        var arrow = Layer(content: .arrow(from: CGPoint(x: 20, y: 40), to: .zero))
        arrow.end = Layer.Anchor(layer: target.id)
        var document = ShotDocument(layers: [arrow, target])
        document.followAnchors(renderer: renderer, canvas: canvas)
        let before = try #require(document.layers[0].ends)
        #expect(before.from == CGPoint(x: 20, y: 40))
        #expect(before.to.y == 40)
        #expect((80 ..< 100).contains(before.to.x), "The tip stops just before the outline")

        document.layers[1] = target.translated(by: CGVector(dx: 30, dy: 0))
        document.followAnchors(renderer: renderer, canvas: canvas)
        #expect(document.layers[0].ends?.to == CGPoint(x: before.to.x + 30, y: 40))

        document.layers.remove(at: 1)
        document.followAnchors(renderer: renderer, canvas: canvas)
        #expect(document.layers[0].ends?.to == CGPoint(x: before.to.x + 30, y: 40))
        #expect(document.layers[0].end == nil)
    }

    /// Pulled by its middle, it goes through the pointer, and close to the straight way it is straight again.
    @Test func anArrowBendsToWhereItsMiddleIsPulled() throws {
        let arrow = Layer(content: .arrow(from: CGPoint(x: 20, y: 80), to: CGPoint(x: 180, y: 80)))
        let bent = arrow.movingHandle(2, to: CGPoint(x: 90, y: 40), renderer: renderer)
        #expect(bent.bend == 0.25)
        #expect(bent.handles(renderer: renderer).last == CGPoint(x: 100, y: 40))
        #expect(bent.ends?.to == CGPoint(x: 180, y: 80))
        #expect(bent.contains(CGPoint(x: 100, y: 40), slop: 2, renderer: renderer, canvas: canvas))
        #expect(!bent.contains(CGPoint(x: 100, y: 80), slop: 2, renderer: renderer, canvas: canvas))
        #expect(bent.frame(renderer: renderer, canvas: canvas).minY == 40, "Cropping would leave it out")
        #expect(bent.movingHandle(2, to: CGPoint(x: 90, y: 77), renderer: renderer).bend == nil)
    }

    @Test func aBentArrowTouchesWhatHoldsItOnTheSideItComesFrom() throws {
        let target = Layer(content: .rectangle(CGRect(x: 100, y: 60, width: 40, height: 30)))
        var arrow = Layer(content: .arrow(from: CGPoint(x: 10, y: 75), to: .zero))
        arrow.end = Layer.Anchor(layer: target.id)
        arrow.bend = 0.5
        var document = ShotDocument(layers: [target, arrow])
        document.followAnchors(renderer: renderer, canvas: canvas)
        let tip = try #require(document.layers[1].ends?.to)
        #expect(tip.y < 60 && tip.x > 100)
    }

    @Test func aLoupeIsHeldApartFromWhatItShows() throws {
        let layer = Layer(content: .loupe(Loupe(CGRect(x: 10, y: 10, width: 20, height: 10), center: CGPoint(x: 120, y: 50), zoom: 2)))
        func loupe(_ layer: Layer) throws -> Loupe {
            let found: Loupe? = if case let .loupe(loupe) = layer.content { loupe } else { nil }
            return try #require(found)
        }
        let delta = CGVector(dx: 5, dy: 3)
        let pulled = try loupe(layer.pulled(by: delta, from: CGPoint(x: 120, y: 50)))
        #expect(pulled.center == CGPoint(x: 125, y: 53) && pulled.source.minX == 10)
        let aimed = try loupe(layer.pulled(by: delta, from: CGPoint(x: 12, y: 12)))
        #expect(aimed.center == CGPoint(x: 120, y: 50) && aimed.source.origin == CGPoint(x: 15, y: 13))
        #expect(try loupe(layer.movingHandle(2, to: CGPoint(x: 150, y: 60), renderer: renderer)).zoom == 3)
    }

    @Test func aPlaceInsideALayerGrowsWithIt() {
        let target = Layer(content: .rectangle(CGRect(x: 100, y: 20, width: 40, height: 40)))
        var arrow = Layer(content: .arrow(from: CGPoint(x: 20, y: 40), to: .zero))
        arrow.end = Layer.Anchor(layer: target.id, place: CGPoint(x: 1, y: 0.5))
        var document = ShotDocument(layers: [target.movingHandle(2, to: CGPoint(x: 180, y: 80), renderer: renderer), arrow])
        document.followAnchors(renderer: renderer, canvas: canvas)
        #expect(document.layers[1].ends?.to == CGPoint(x: 180, y: 50))
    }
}
