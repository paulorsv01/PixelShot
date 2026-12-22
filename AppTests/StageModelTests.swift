import AppKit
import PixelKit
import Testing
@testable import PixelShot

@MainActor
struct StageModelTests {
    private final class Result {
        var outcomes: [StageModel.Outcome] = []
    }

    private let result = Result()

    private func stage(_ mode: StageModel.Mode = .area, request: StageModel.Request? = nil) async -> StageModel {
        let model = StageModel(displays: [Screens.display()], mode: mode, request: request)
        model.onOutcome = { [result] in result.outcomes.append($0) }
        await model.prepare()
        return model
    }

    private func drag(
        _ model: StageModel, from: (CGFloat, CGFloat), to: (CGFloat, CGFloat), modifiers: NSEvent.ModifierFlags = []
    ) {
        model.pointerDown(at: CGPoint(x: from.0, y: from.1), on: 1, modifiers: modifiers)
        model.pointerDragged(to: CGPoint(x: to.0, y: to.1), modifiers: modifiers)
        model.pointerUp(modifiers: modifiers)
    }

    private var area: (rect: PixelRect, layers: [Layer], isPrivate: Bool)? {
        guard case let .area(_, rect, layers, _, isPrivate) = result.outcomes.last else { return nil }
        return (rect, layers, isPrivate)
    }

    @Test func draggingCapturesTheAreaOnMouseUp() async {
        let model = await stage()
        drag(model, from: (150, 120), to: (50, 70))
        #expect(area?.rect == PixelRect(x: 50, y: 70, width: 100, height: 50))
        #expect(area?.isPrivate == false)
    }

    @Test func aDragPastTheEdgeReachesTheLastPixel() async {
        let model = await stage()
        drag(model, from: (300, 200), to: (900, 900))
        #expect(area?.rect == PixelRect(x: 300, y: 200, width: 100, height: 100))
    }

    /// Only a drag selects an area. A window under the pointer is neither offered nor taken.
    @Test func aStrayClickCapturesNothing() async {
        let model = await stage()
        model.pointerMoved(to: CGPoint(x: 150, y: 100), on: 1)
        #expect(model.highlight == nil)
        drag(model, from: (150, 100), to: (152, 101))
        #expect(result.outcomes.isEmpty)
    }

    @Test func spaceGoesFromAreasToWindowsAndBack() async {
        let model = await stage()
        model.pointerMoved(to: CGPoint(x: 150, y: 100), on: 1)
        model.holdSpace(true)
        model.holdSpace(false)
        #expect(model.highlight == Screens.front.frame)
        model.holdSpace(true)
        #expect(model.mode == .area)
    }

    @Test func clickingPicksTheFrontmostWindowEvenWithAShakyHand() async throws {
        let model = await stage(.window)
        drag(model, from: (150, 100), to: (152, 101))
        guard case let .window(_, window, _, _, _) = result.outcomes.last else {
            Issue.record("Expected a window capture")
            return
        }
        #expect(window == Screens.front)
    }

    @Test func controlMakesTheCapturePrivate() async {
        let model = await stage()
        drag(model, from: (10, 10), to: (90, 90), modifiers: .control)
        #expect(area?.isPrivate == true)
    }

    @Test func escapeDropsTheGestureBeforeClosing() async {
        let model = await stage()
        model.pointerDown(at: CGPoint(x: 10, y: 10), on: 1, modifiers: [])
        model.pointerDragged(to: CGPoint(x: 100, y: 100), modifiers: [])
        model.press(.escape)
        model.pointerUp(modifiers: [])
        #expect(result.outcomes.isEmpty)
        model.press(.escape)
        guard case .cancelled = result.outcomes.last else {
            Issue.record("Expected the stage to close")
            return
        }
    }

    @Test func arrowsAdjustTheSelectionByOnePixel() async {
        let model = await stage()
        model.pointerDown(at: CGPoint(x: 10, y: 10), on: 1, modifiers: [])
        model.pointerDragged(to: CGPoint(x: 100, y: 100), modifiers: [])
        model.press(.arrow(dx: 1, dy: 0))
        model.press(.arrow(dx: 0, dy: -10))
        #expect(model.highlight == PixelRect(x: 10, y: 10, width: 91, height: 80))
    }

    @Test func spaceMovesTheSelectionWithoutResizingIt() async {
        let model = await stage()
        model.pointerDown(at: CGPoint(x: 10, y: 10), on: 1, modifiers: [])
        model.pointerDragged(to: CGPoint(x: 110, y: 60), modifiers: [])
        model.holdSpace(true)
        model.pointerDragged(to: CGPoint(x: 140, y: 80), modifiers: [])
        #expect(model.highlight == PixelRect(x: 40, y: 30, width: 100, height: 50))
        // Pushing against the edge must not shrink it either.
        model.pointerDragged(to: CGPoint(x: 400, y: 80), modifiers: [])
        #expect(model.highlight == PixelRect(x: 300, y: 30, width: 100, height: 50))
    }

    @Test func returnCapturesExactlyWhatWasMeasured() async {
        let model = await stage(.measure)
        drag(model, from: (30, 50), to: (150, 120))
        #expect(model.measuredBounds == Screens.left)
        model.press(.confirm)
        #expect(area?.rect == Screens.left)
        #expect(area?.layers.isEmpty == true)
    }

    @Test func returnWithoutMeasurementsCapturesTheDisplay() async {
        let model = await stage()
        model.press(.confirm)
        #expect(area?.rect == PixelRect(x: 0, y: 0, width: 400, height: 300))
    }

    @Test func optionKeepsTheMeasuredAreaAsDrawn() async {
        let model = await stage(.measure)
        drag(model, from: (30, 50), to: (150, 120), modifiers: .option)
        #expect(model.measuredBounds == PixelRect(x: 30, y: 50, width: 120, height: 70))
    }

    @Test func clickingAGapHoldsItsSizeAndTheCaptureKeepsIt() async throws {
        let model = await stage(.measure)
        drag(model, from: (150, 80), to: (150, 80))
        model.press(.character("m"))
        drag(model, from: (100, 40), to: (200, 120))
        let layer = try #require(area?.layers.first)
        #expect(layer.content == .distance(from: CGPoint(x: 40, y: 40), to: CGPoint(x: 60, y: 40)))
    }

    @Test func guidesSnapToTheNearestEdge() async {
        let model = await stage(.measure)
        model.pointerMoved(to: CGPoint(x: 43, y: 80), on: 1)
        model.press(.character("v"))
        #expect(model.layers[1]?.map(\.content) == [.guide(.vertical, position: 40)])
        model.press(.delete)
        #expect(model.layers[1]?.isEmpty == true)
    }

    @Test func dpNeedsTheRealSizeOfAMeasurement() async {
        StageModel.lastPixelsPerDp = nil
        let model = await stage(.measure)
        model.select(.dp)
        #expect(model.isSettingScale)
        model.setScale(length: 40)
        #expect(model.ruler == .pixels)

        drag(model, from: (30, 50), to: (150, 120))
        model.setScale(length: 40)
        #expect(!model.isSettingScale)
        #expect(model.ruler.label(100) == "40 dp")

        // The next freeze remembers the scale, and choosing dp again asks for a new one.
        let next = await stage(.measure)
        next.select(.dp)
        #expect(next.ruler.label(50) == "20 dp")
        next.select(.dp)
        #expect(next.isSettingScale)
        next.press(.escape)
        #expect(!next.isSettingScale)
        #expect(result.outcomes.isEmpty)
    }

    @Test func theToleranceStaysInRange() async {
        let model = await stage(.measure)
        for _ in 0 ..< 100 { model.press(.character("]")) }
        #expect(model.tolerance == EdgeDetector.toleranceRange.upperBound)
        for _ in 0 ..< 100 { model.press(.character("[")) }
        #expect(model.tolerance == EdgeDetector.toleranceRange.lowerBound)
    }

    @Test func theLastAreaCanBeRepeated() async {
        let first = await stage()
        drag(first, from: (10, 20), to: (110, 90))
        let second = await stage()
        second.press(.character("r"))
        #expect(result.outcomes.count == 2)
        #expect(area?.rect == PixelRect(x: 10, y: 20, width: 100, height: 70))
    }

    @Test func aPastedReferenceMovesWithoutTouchingTheCapture() async throws {
        let model = await stage()
        model.select(.reference)
        #expect(model.mode == .area)

        model.paste(Screens.image(width: 100, height: 50, boxes: []))
        #expect(model.reference?.frame == PixelRect(x: 150, y: 125, width: 100, height: 50))
        drag(model, from: (200, 150), to: (180, 160))
        model.press(.arrow(dx: 1, dy: 0))
        #expect(model.reference?.origin == PixelPoint(x: 131, y: 135))
        model.press(.character("-"))
        #expect(model.reference?.frame == PixelRect(x: 131, y: 135, width: 50, height: 25))
        #expect(result.outcomes.isEmpty)

        model.press(.delete)
        #expect(model.reference == nil)
        #expect(model.mode == .area)
    }

    @Test func onlyReturnAcceptsWhatACommandAsksFor() async {
        let wanted = PixelRect(x: 30, y: 30, width: 60, height: 40)
        let model = await stage(request: .init(proposal: .init(displayID: 1, rect: wanted)))
        #expect(model.highlight == wanted)
        drag(model, from: (50, 50), to: (50, 50))
        #expect(result.outcomes.isEmpty)
        model.press(.confirm)
        #expect(area?.rect == wanted)
    }
}
