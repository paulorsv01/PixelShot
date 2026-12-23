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

    private func stage(
        _ mode: StageModel.Mode = .area, medium: StageModel.Medium = .photo, request: StageModel.Request? = nil
    ) async -> StageModel {
        let model = StageModel(displays: [Screens.display()], mode: mode, medium: medium, request: request)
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

    private var recording: (target: RecordingTarget, isPrivate: Bool)? {
        guard case let .record(_, target, _, _, isPrivate) = result.outcomes.last else { return nil }
        return (target, isPrivate)
    }

    /// The pixels are only read when something is measured, which here starts after the screen froze.
    @Test(.timeLimit(.minutes(1))) func measuringWorksAfterStartingWithAnArea() async {
        let model = await stage(.area)
        model.select(.measure)
        while model.buffers[1] == nil { await Task.yield() }
        model.pointerMoved(to: CGPoint(x: 150, y: 80), on: 1)
        #expect(model.hoveredColor != nil)
    }

    @Test func draggingCapturesTheAreaOnMouseUp() async {
        let model = await stage()
        drag(model, from: (150, 120), to: (50, 70))
        #expect(area?.rect == PixelRect(x: 50, y: 70, width: 100, height: 50))
        #expect(area?.isPrivate == false)
    }

    private func shaped(_ shape: AreaShape, medium: StageModel.Medium = .photo) async -> StageModel {
        StageModel.lastRecordedAreas = [:]
        let model = await stage(medium: medium)
        model.chosenShape = { shape }
        return model
    }

    /// A picture for a slide is useless when it is one pixel off, also where the display ends.
    @Test func anAreaKeepsItsProportionsUpToTheEdge() async {
        let model = await shaped(AreaShape(kind: .wide))
        drag(model, from: (10, 10), to: (170, 20))
        #expect(area?.rect == PixelRect(x: 10, y: 10, width: 160, height: 90))
        drag(model, from: (240, 200), to: (900, 900))
        #expect(area?.rect == PixelRect(x: 240, y: 200, width: 160, height: 90))
    }

    @Test func anAreaOfAFixedSizeIsPlacedWithAClick() async {
        let model = await shaped(AreaShape(kind: .size, width: 100, height: 60))
        model.pointerMoved(to: CGPoint(x: 200, y: 100), on: 1)
        #expect(model.highlight == PixelRect(x: 150, y: 70, width: 100, height: 60))
        drag(model, from: (200, 100), to: (390, 290))
        #expect(area?.rect == PixelRect(x: 300, y: 240, width: 100, height: 60))
    }

    @Test func aFixedSizeLargerThanTheDisplayIsAllOfIt() async {
        let model = await shaped(AreaShape(kind: .size, width: 9000, height: 60))
        drag(model, from: (200, 100), to: (200, 100))
        #expect(area?.rect == PixelRect(x: 0, y: 70, width: 400, height: 60))
    }

    /// The area of a video is pulled into place, and each side and corner has to respect what was chosen.
    @Test(arguments: [(260, 145, 300, 145), (260, 190, 280, 230), (180, 100, 180, 50), (100, 100, 60, 90)])
    func pullingAnAreaKeepsItsProportions(from x: CGFloat, _ y: CGFloat, to endX: CGFloat, _ endY: CGFloat) async throws {
        let model = await shaped(AreaShape(kind: .wide), medium: .video)
        drag(model, from: (100, 100), to: (260, 190))
        let before = try #require(model.selection)
        #expect(before == PixelRect(x: 100, y: 100, width: 160, height: 90))
        model.pointerMoved(to: CGPoint(x: x, y: y), on: 1)
        drag(model, from: (x, y), to: (endX, endY))
        let after = try #require(model.selection)
        #expect(after.width > before.width)
        #expect(abs(Double(after.width) / Double(after.height) - 16 / 9) < 0.03)
        // What isn't pulled stays where it was.
        if x > 200 { #expect(after.x == before.x) }
        if y < 110 { #expect(after.maxY == before.maxY) }
    }

    @Test func choosingAShapeChangesWhatIsSelectedAroundItsMiddle() async {
        let model = await stage(medium: .video)
        StageModel.lastRecordedAreas = [:]
        drag(model, from: (100, 100), to: (200, 200))
        model.chosenShape = { AreaShape(kind: .size, width: 60, height: 40) }
        model.reshapeSelection()
        #expect(model.selection == PixelRect(x: 120, y: 130, width: 60, height: 40))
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

    @Test func shiftKeepsTheOtherSideOfAGap() async throws {
        let model = await stage(.measure)
        // Between the boxes: 20 pixels across, and as tall as the page allows.
        model.keepsLongerSide = true
        drag(model, from: (150, 80), to: (150, 80))
        model.keepsLongerSide = false
        drag(model, from: (150, 80), to: (150, 80))
        let held = try #require(model.layers[1]).map(\.content)
        guard case let .distance(from, to) = held[0], case let .distance(shortFrom, shortTo) = held[1] else {
            Issue.record("Expected two distances, got \(held)")
            return
        }
        #expect(from.x == to.x && to.y - from.y > 20)
        #expect(shortFrom.y == shortTo.y && shortTo.x - shortFrom.x == 20)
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

    /// Half of the page is only a little darker.
    @Test func `The keys choose which edges stop a measurement, and the next one starts with the same`() async {
        let image = Screens.image(
            width: 400, height: 300, boxes: [PixelRect(x: 200, y: 0, width: 200, height: 300)],
            color: CGColor(srgbRed: 0.96, green: 0.96, blue: 0.96, alpha: 1)
        )
        let display = FrozenDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 400, height: 300), scale: 1, image: image, windows: [])
        let model = StageModel(displays: [display], mode: .measure)
        var kept: [EdgeDetector.Sensitivity] = []
        model.onSensitivity = { kept.append($0) }
        await model.prepare()
        model.pointerMoved(to: CGPoint(x: 150, y: 150), on: 1)
        for _ in 0 ..< 3 { model.press(.character("[")) }
        #expect(model.sensitivity == .low)
        #expect(model.liveSpan?.rect.maxX == 400)
        for _ in 0 ..< 3 { model.press(.character("]")) }
        #expect(model.sensitivity == .high)
        #expect(model.liveSpan?.rect.maxX == 200)
        #expect(kept.last == .high)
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

    // MARK: - Video

    private func video(_ mode: StageModel.Mode = .area) async -> StageModel {
        StageModel.lastRecordedAreas = [:]
        return await stage(mode, medium: .video)
    }

    @Test func theAreaOfAVideoWaitsToBeConfirmed() async {
        let model = await video()
        drag(model, from: (50, 40), to: (250, 140))
        #expect(result.outcomes.isEmpty)
        #expect(model.highlight == PixelRect(x: 50, y: 40, width: 200, height: 100))
        model.press(.confirm)
        #expect(recording?.target == .area(PixelRect(x: 50, y: 40, width: 200, height: 100)))
        #expect(recording?.isPrivate == false)
    }

    /// They would disappear at the moment when somebody wants to talk about them.
    @Test(arguments: [StageModel.Mode.area, .window]) func whatWasMeasuredGoesIntoTheRecording(mode: StageModel.Mode) async {
        let model = await stage(.measure)
        model.pointerMoved(to: CGPoint(x: 150, y: 80), on: 1)
        model.pointerDown(at: CGPoint(x: 150, y: 80), on: 1, modifiers: [])
        model.pointerUp(modifiers: [])
        model.select(.video)
        model.select(mode)
        if mode == .area { drag(model, from: (20, 40), to: (220, 190)) } else { drag(model, from: (120, 80), to: (120, 80)) }
        model.confirm()
        guard case let .record(_, _, layers, _, _) = result.outcomes.last else {
            Issue.record("Expected a recording")
            return
        }
        // From the corner of what is recorded, which is at the same place in both.
        #expect(layers.map(\.content) == [.distance(from: CGPoint(x: 120, y: 40), to: CGPoint(x: 140, y: 40))])
    }

    @Test func theAreaOfAVideoCanBeResizedAndMoved() async {
        let model = await video()
        drag(model, from: (50, 40), to: (250, 140))
        drag(model, from: (252, 142), to: (272, 122))
        #expect(model.selection == PixelRect(x: 50, y: 40, width: 220, height: 80))
        drag(model, from: (48, 80), to: (28, 200))
        #expect(model.selection == PixelRect(x: 30, y: 40, width: 240, height: 80))
        // The inside moves it, and the edge of the display must not shrink it.
        drag(model, from: (100, 80), to: (0, 90))
        #expect(model.selection == PixelRect(x: 0, y: 50, width: 240, height: 80))
        model.press(.arrow(dx: 10, dy: -1))
        #expect(model.selection == PixelRect(x: 10, y: 49, width: 240, height: 80))
        // Anywhere else starts over.
        drag(model, from: (300, 200), to: (380, 280))
        #expect(model.selection == PixelRect(x: 300, y: 200, width: 80, height: 80))
    }

    @Test func escapeUndoesAnAdjustmentBeforeClosing() async {
        let model = await video()
        drag(model, from: (50, 40), to: (250, 140))
        model.pointerDown(at: CGPoint(x: 250, y: 90), on: 1, modifiers: [])
        model.pointerDragged(to: CGPoint(x: 100, y: 90), modifiers: [])
        model.press(.escape)
        #expect(model.selection == PixelRect(x: 50, y: 40, width: 200, height: 100))
        #expect(result.outcomes.isEmpty)
    }

    @Test func theLastRecordedAreaIsAlreadySelected() async {
        let first = await video()
        drag(first, from: (50, 40), to: (250, 140))
        first.press(.confirm)
        let second = await stage(medium: .video)
        #expect(second.selection == PixelRect(x: 50, y: 40, width: 200, height: 100))
        // Pictures have their own last area and never start with one selected.
        #expect(await stage().highlight == nil)
    }

    /// Nobody could look at the camera or change an option when a click on a window started the recording.
    @Test func aWindowWaitsToBeRecordedToo() async {
        let model = await video(.window)
        drag(model, from: (230, 100), to: (230, 100))
        #expect(result.outcomes.isEmpty && model.recordingTarget == .window(Screens.back))
        drag(model, from: (150, 100), to: (150, 100))
        // It stays chosen on the way to the button.
        model.pointerMoved(to: CGPoint(x: 230, y: 100), on: 1)
        #expect(model.highlight == Screens.front.frame)
        model.press(.confirm, modifiers: .control)
        #expect(recording?.target == .window(Screens.front))
        #expect(recording?.isPrivate == true)
    }

    @Test func returnWithoutAnAreaRecordsTheDisplay() async {
        let model = await video()
        model.press(.confirm)
        #expect(recording?.target == .area(PixelRect(x: 0, y: 0, width: 400, height: 300)))
        #expect(StageModel.lastRecordedAreas.isEmpty)
    }

    @Test func whatCannotBeFilmedGoesBackToPhotos() async {
        let model = await video()
        model.select(.scroll)
        #expect(model.medium == .photo)
        model.press(.character("v"))
        #expect(model.medium == .video && model.mode == .area)
        model.press(.character("m"))
        #expect(model.medium == .photo)
        // While measuring, the same key drops a vertical guide.
        model.pointerMoved(to: CGPoint(x: 43, y: 80), on: 1)
        model.press(.character("v"))
        #expect(model.medium == .photo && model.layers[1]?.count == 1)
    }

    @Test func theWholeDisplayWaitsToBeRecordedAndADragReplacesIt() async {
        let model = await video()
        model.selectDisplay()
        #expect(model.recordsDisplay && result.outcomes.isEmpty)
        drag(model, from: (50, 50), to: (250, 200))
        #expect(model.selection == PixelRect(x: 50, y: 50, width: 200, height: 150))
        model.selectDisplay()
        model.press(.confirm)
        #expect(recording?.target == .area(Screens.display().bounds))
    }

    @Test func goingBackToPhotosLeavesMeasuring() async {
        let model = await stage(.measure)
        model.select(.photo)
        #expect(model.mode == .area)
    }

    @Test func aCommandNeverStartsAVideo() async {
        let model = await stage(request: .init())
        model.press(.character("v"))
        #expect(model.medium == .photo)
    }

    @Test func aClickOutsideTheOptionsOnlyClosesThem() async {
        let model = await video(.window)
        model.isShowingOptions = true
        drag(model, from: (150, 100), to: (150, 100))
        #expect(!model.isShowingOptions)
        #expect(result.outcomes.isEmpty)
    }

    /// The number people paste into a style sheet, whatever the display does to it.
    @Test func cCopiesTheColourUnderThePointer() async {
        let model = await stage(.measure)
        var copied: [String] = []
        model.onCopy = { copied.append($0) }
        model.pointerMoved(to: CGPoint(x: 5, y: 5), on: 1)
        model.press(.character("c"))
        #expect(copied == ["#FFFFFF"])
        #expect(model.copiedColor?.hex == "#FFFFFF")
        model.pointerMoved(to: CGPoint(x: 60, y: 80), on: 1)
        #expect(model.hoveredColor?.hex == "#1A66F2")
        // Outside of Measure there is no colour on the screen, so nothing should replace what was copied before.
        model.press(.character("m"))
        model.press(.character("c"))
        #expect(copied.count == 1)
    }

    @Test func measuringAnObjectTellsHowWellItReads() async throws {
        let model = await stage(.measure)
        #expect(model.contrast == nil)
        drag(model, from: (30, 50), to: (150, 120))
        let contrast = try #require(model.contrast)
        #expect(Set([contrast.foreground.hex, contrast.background.hex]) == ["#FFFFFF", "#1A66F2"])
        #expect(contrast.level == .text)
        model.press(.delete)
        #expect(model.contrast == nil)
    }
}
