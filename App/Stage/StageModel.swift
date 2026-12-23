import AppKit
import Observation
import PixelKit

/// The frozen screen: what is under the pointer, what is selected and what has been measured.
/// Views forward events here and draw the result, so the whole interaction runs without a window.
@Observable
final class StageModel {
    enum Mode: Equatable {
        case area, window, scroll, text, measure, reference

        /// Only what stays the same size can be recorded.
        var allowsVideo: Bool { self == .area || self == .window }
    }

    /// What the choice becomes.
    enum Medium {
        case photo, video
    }

    /// A picture laid over the frozen screen to compare the two, such as an exported design.
    struct Reference {
        static let zooms: [CGFloat] = [0.25, 0.5, 1, 2, 3]

        let image: CGImage
        let displayID: CGDirectDisplayID
        var origin: PixelPoint
        var zoom: CGFloat = 1
        var opacity = 0.5
        /// Shows only what differs: equal pixels turn black.
        var showsDifference = false

        var frame: PixelRect {
            PixelRect(
                x: origin.x, y: origin.y,
                width: max(1, Int((CGFloat(image.width) * zoom).rounded())),
                height: max(1, Int((CGFloat(image.height) * zoom).rounded()))
            )
        }
    }

    enum Outcome {
        case cancelled
        case area(FrozenDisplay, PixelRect, layers: [Layer], ruler: Ruler, isPrivate: Bool)
        case window(FrozenDisplay, FrozenWindow, layers: [Layer], ruler: Ruler, isPrivate: Bool)
        case scroll(FrozenDisplay, PixelRect)
        case text(FrozenDisplay, PixelRect)
        case record(FrozenDisplay, RecordingTarget, layers: [Layer], ruler: Ruler, isPrivate: Bool)
    }

    enum Key: Equatable {
        case escape, confirm, delete
        case arrow(dx: Int, dy: Int)
        case character(Character)
    }

    struct Drag {
        var start: PixelPoint
        var end: PixelPoint
        var snaps: Bool
        /// How wide it is for its height, when that is held, and the display that it can't leave then.
        var ratio: Double?
        let bounds: PixelRect
        /// Set while Space is held, when the whole selection follows the pointer.
        var grip: PixelPoint?

        var rect: PixelRect {
            guard let ratio else { return PixelRect(from: start, to: end) }
            return PixelRect(from: start, to: end, ratio: ratio, within: bounds)
        }
    }

    /// Changes the area of a video before it starts, by its sides or as a whole.
    private struct Adjustment {
        /// The sides that follow the pointer. All of them stay when the whole area moves.
        let edges: Edges
        let original: PixelRect
    }

    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1)
        static let right = Edges(rawValue: 2)
        static let top = Edges(rawValue: 4)
        static let bottom = Edges(rawValue: 8)
    }

    /// A capture asked for by a command. Only Return accepts it, so a stray click never does.
    struct Request {
        /// What the command wants. Nil when the user is the one to choose.
        var proposal: Proposal?

        struct Proposal {
            let displayID: CGDirectDisplayID
            let rect: PixelRect
            var window: FrozenWindow?
        }
    }

    /// The last area captured on each display, for repeating it.
    static var lastAreas: [CGDirectDisplayID: PixelRect] = [:]
    /// The last area recorded on each display. It is already selected the next time.
    static var lastRecordedAreas: [CGDirectDisplayID: PixelRect] = [:]
    /// The last scale set for dp, since it stays right while the measured device keeps its size on screen.
    static var lastPixelsPerDp: Double?

    let displays: [FrozenDisplay]
    let request: Request?
    private(set) var mode: Mode
    private(set) var medium: Medium
    /// The area chosen on each display for a video. It can be adjusted until the recording starts.
    private var selections: [CGDirectDisplayID: PixelRect] = [:]
    /// And the window.
    private var chosenWindows: [CGDirectDisplayID: FrozenWindow] = [:]
    var isShowingOptions = false
    /// What the options say. Read each time, because they can change while the stage is open.
    @ObservationIgnored var chosenShape: () -> AreaShape = { AreaShape() }
    /// Gets what an option needs from macOS, and says whether it can be turned on.
    @ObservationIgnored var ask: @MainActor (RecordingAccess) async -> Bool = RecordingAccess.allows
    /// What is written on each display, for pointing at it. A drag doesn't need to wait for this.
    private(set) var texts: [CGDirectDisplayID: PictureText] = [:]
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private let read: ReadText
    /// While Shift is down, a click keeps the longer side of a gap.
    var keepsLongerSide = false
    private(set) var activeID: CGDirectDisplayID?
    private(set) var pointer: PixelPoint?
    private(set) var drag: Drag?
    private(set) var layers: [CGDirectDisplayID: [Layer]] = [:]
    private(set) var reference: Reference?
    private(set) var unit: Ruler.Unit = .px
    /// While true, the bar asks for the real size of the last measurement.
    private(set) var isSettingScale = false
    private var pixelsPerDp = StageModel.lastPixelsPerDp
    private(set) var tolerance = EdgeDetector.defaultTolerance

    @ObservationIgnored var onOutcome: ((Outcome) -> Void)?
    @ObservationIgnored var onCopy: ((String) -> Void)?
    /// Says so for a moment, next to the pointer.
    private(set) var copiedColor: PixelColor?
    /// How well what was measured last reads.
    private(set) var contrast: Contrast?
    private(set) var buffers: [CGDirectDisplayID: PixelBuffer] = [:]
    /// Where the mouse went down. It becomes a drag only after moving far enough to be on purpose.
    @ObservationIgnored private var press: (point: PixelPoint, snaps: Bool)?
    private var adjustment: Adjustment?
    /// Where the reference was when the drag that moves it began.
    @ObservationIgnored private var referenceStart: PixelPoint?
    private static let dragThreshold: CGFloat = 4
    /// How far from a side of the selection, in points, the pointer still takes hold of it.
    private static let gripReach: CGFloat = 8

    init(
        displays: [FrozenDisplay], mode: Mode, medium: Medium = .photo, request: Request? = nil,
        read: @escaping ReadText = { try await TextReader().read($0) }
    ) {
        self.displays = displays
        self.read = read
        self.mode = mode
        self.medium = mode.allowsVideo ? medium : .photo
        self.request = request
        for display in displays {
            selections[display.id] = Self.lastRecordedAreas[display.id]?.intersection(display.bounds)
        }
        activeID = request?.proposal?.displayID ?? displays.first?.id
    }

    /// Gets what the mode needs off the main actor. Only measuring looks at the pixels, and it starts to work as soon as
    /// each display is ready, the one under the pointer first.
    func prepare() async {
        if mode == .text { readTexts() }
        guard mode == .measure else { return }
        for display in displays.filter({ $0.id == activeID }) + displays.filter({ $0.id != activeID }) where buffers[display.id] == nil {
            buffers[display.id] = await Self.readPixels(display.image)
        }
    }

    @concurrent private static func readPixels(_ image: CGImage) async -> PixelBuffer? { PixelBuffer(image) }

    // MARK: - What to draw

    var active: FrozenDisplay? { displays.first { $0.id == activeID } }

    var ruler: Ruler {
        switch unit {
        case .px: .pixels
        case .pt: Ruler(unit: .pt, pixelsPerUnit: Double(active?.scale ?? 1))
        case .dp: Ruler(unit: .dp, pixelsPerUnit: pixelsPerDp ?? 1)
        }
    }

    private var proposal: Request.Proposal? {
        guard mode == .area || mode == .window, let proposal = request?.proposal, proposal.displayID == activeID else {
            return nil
        }
        return proposal
    }

    var hoveredWindow: FrozenWindow? {
        guard mode == .window, proposal == nil, drag == nil, let pointer, let active else { return nil }
        return active.windows.first { $0.frame.contains(pointer) }
    }

    /// What the area is held to. A command that asks for one gets exactly what it is shown.
    var shape: AreaShape { request == nil && mode == .area ? chosenShape() : AreaShape() }

    /// Where a click puts an area of a fixed size.
    private var placedArea: PixelRect? {
        guard drag == nil, adjustment == nil, let pointer, let active, let size = sizeThatFits else { return nil }
        return PixelRect(x: pointer.x - size.width / 2, y: pointer.y - size.height / 2, width: size.width, height: size.height)
            .clamped(to: active.bounds)
    }

    private var sizeThatFits: (width: Int, height: Int)? {
        guard let size = shape.size, let bounds = active?.bounds else { return nil }
        return (min(size.width, bounds.width), min(size.height, bounds.height))
    }

    /// The words under the pointer, with the lines they are read with.
    var hoveredText: PixelRect? {
        guard mode == .text, drag == nil, let pointer, let activeID else { return nil }
        return texts[activeID]?.paragraph(at: pointer)
    }

    /// The rectangle a click or the end of the current drag would use.
    var highlight: PixelRect? {
        guard let active else { return nil }
        if let drag { return drag.rect }
        if let selection { return selection }
        if let chosenWindow { return chosenWindow.frame.intersection(active.bounds) }
        if let proposal { return proposal.rect.intersection(active.bounds) }
        if let placedArea { return placedArea }
        if let hoveredText { return hoveredText.padded(by: Int(4 * active.scale)).intersection(active.bounds) }
        return hoveredWindow?.frame.intersection(active.bounds)
    }

    /// The area waiting to be recorded.
    var selection: PixelRect? {
        guard medium == .video, mode == .area, let activeID else { return nil }
        return selections[activeID]
    }

    /// The window waiting to be recorded.
    var chosenWindow: FrozenWindow? {
        guard medium == .video, mode == .window, let activeID else { return nil }
        return chosenWindows[activeID]
    }

    /// What `confirm()` would record on the display with the pointer.
    var recordingTarget: RecordingTarget? { selection.map(RecordingTarget.area) ?? chosenWindow.map(RecordingTarget.window) }

    /// Whether something waits to be recorded on any display.
    var canRecord: Bool { medium == .video && (mode == .area ? !selections.isEmpty : mode == .window && !chosenWindows.isEmpty) }

    /// The whole display was chosen for a video.
    var recordsDisplay: Bool { selection != nil && selection == active?.bounds }

    var isDragging: Bool { drag != nil || adjustment != nil }

    /// The sides of the selection under the pointer, empty for its inside. Nil when the pointer is away from it.
    var grip: Edges? {
        guard drag == nil, let selection, let pointer, let active else { return nil }
        if let adjustment { return adjustment.edges }
        // There is nowhere to move or pull it, and a drag means that only a part is wanted after all.
        guard !recordsDisplay else { return nil }
        let reach = Int(Self.gripReach * active.scale)
        func isNear(_ position: Int, _ side: Int) -> Bool { abs(position - side) <= reach }
        guard (selection.x - reach ... selection.maxX + reach).contains(pointer.x),
              (selection.y - reach ... selection.maxY + reach).contains(pointer.y) else { return nil }
        // Of an area with a fixed size, only the place can change.
        guard shape.size == nil else { return [] }
        var edges: Edges = []
        if isNear(pointer.x, selection.maxX) { edges.insert(.right) } else if isNear(pointer.x, selection.x) { edges.insert(.left) }
        if isNear(pointer.y, selection.maxY) { edges.insert(.bottom) } else if isNear(pointer.y, selection.y) { edges.insert(.top) }
        return edges
    }

    var liveSpan: EdgeSpan? {
        guard mode == .measure, drag == nil, let pointer, let activeID else { return nil }
        return detector(activeID)?.span(at: pointer)
    }

    /// The direction of the gap that a click keeps.
    var keptAxis: EdgeDetector.Axis? { liveSpan.map { keepsLongerSide ? $0.shorterAxis.other : $0.shorterAxis } }

    /// The colour under the pointer.
    var hoveredColor: PixelColor? {
        guard mode == .measure, drag == nil, let pointer, let activeID else { return nil }
        return buffers[activeID]?.color(at: pointer)
    }

    func copy(_ color: PixelColor) {
        onCopy?(color.hex)
        copiedColor = color
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            if self?.copiedColor == color { self?.copiedColor = nil }
        }
    }

    var measuredBounds: PixelRect? {
        guard mode == .measure, let activeID else { return nil }
        return layers[activeID]?.reversed().lazy.compactMap {
            if case let .bounds(rect) = $0.content { rect } else { nil }
        }.first
    }

    /// The last distance, or the width of the last object.
    var lastLength: Int? {
        guard let activeID else { return nil }
        return layers[activeID]?.reversed().lazy.compactMap { layer -> Int? in
            switch layer.content {
            case let .distance(from, to): Int(max(abs(to.x - from.x), abs(to.y - from.y)).rounded())
            case let .bounds(rect): rect.width
            default: nil
            }
        }.first
    }

    // MARK: - Pointer

    func pointerMoved(to location: CGPoint, on id: CGDirectDisplayID) {
        guard !isDragging else { return }
        activeID = id
        pointer = pixel(location)
    }

    func pointerExited(_ id: CGDirectDisplayID) {
        if activeID == id, !isDragging { pointer = nil }
    }

    func pointerDown(at location: CGPoint, on id: CGDirectDisplayID, modifiers: NSEvent.ModifierFlags) {
        activeID = id
        pointer = pixel(location)
        guard !isShowingOptions else {
            // Like a menu, the first click outside only closes it.
            isShowingOptions = false
            return
        }
        if let grip, let selection { adjustment = Adjustment(edges: grip, original: selection) }
        press = (edge(location), snaps: !modifiers.contains(.option))
        referenceStart = mode == .reference ? reference?.origin : nil
    }

    func pointerDragged(to location: CGPoint, modifiers: NSEvent.ModifierFlags) {
        guard let press, let active else { return }
        let end = edge(location)
        pointer = pixel(location)
        if let referenceStart {
            reference?.origin = PixelPoint(
                x: referenceStart.x + end.x - press.point.x, y: referenceStart.y + end.y - press.point.y
            )
            return
        }
        if let adjustment {
            selections[active.id] = adjusted(adjustment, dx: end.x - press.point.x, dy: end.y - press.point.y)
            return
        }
        if drag == nil {
            let distance = hypot(CGFloat(end.x - press.point.x), CGFloat(end.y - press.point.y))
            // An area of a fixed size follows the pointer until it is let go.
            guard distance >= Self.dragThreshold * active.scale, shape.size == nil else { return }
            drag = Drag(start: press.point, end: end, snaps: press.snaps, bounds: active.bounds)
        }
        drag?.ratio = modifiers.contains(.shift) ? 1 : shape.ratio
        if let grip = drag?.grip, let current = drag {
            let dx = min(max(end.x - grip.x, -current.rect.x), active.bounds.maxX - current.rect.maxX)
            let dy = min(max(end.y - grip.y, -current.rect.y), active.bounds.maxY - current.rect.maxY)
            drag?.start = PixelPoint(x: current.start.x + dx, y: current.start.y + dy)
            drag?.end = PixelPoint(x: current.end.x + dx, y: current.end.y + dy)
            drag?.grip = PixelPoint(x: grip.x + dx, y: grip.y + dy)
        } else {
            drag?.end = end
        }
    }

    func pointerUp(modifiers: NSEvent.ModifierFlags) {
        defer {
            drag = nil
            press = nil
            adjustment = nil
            referenceStart = nil
        }
        if let adjustment, selection?.isEmpty == true, let activeID { selections[activeID] = adjustment.original }
        guard press != nil, adjustment == nil, let active else { return }
        let isPrivate = modifiers.contains(.control)
        switch mode {
        case .area, .window:
            if let rect = drag?.rect.intersection(active.bounds) {
                if medium == .video {
                    // A video waits to be confirmed, so that its area, its options and the camera can still change.
                    mode = .area
                    selections[active.id] = rect
                } else {
                    capture(rect, isPrivate: isPrivate)
                }
            } else if let placedArea {
                if medium == .video { selections[active.id] = placedArea } else { capture(placedArea, isPrivate: isPrivate) }
            } else if drag == nil, let window = hoveredWindow {
                if medium == .video { return chosenWindows[active.id] = window }
                onOutcome?(.window(active, window, layers: heldLayers(in: window.frame), ruler: ruler, isPrivate: isPrivate))
            }
        case .scroll:
            if let rect = drag?.rect.intersection(active.bounds) { onOutcome?(.scroll(active, rect)) }
        case .text:
            let area = drag == nil ? hoveredText : drag?.rect
            if let area = area?.intersection(active.bounds) { onOutcome?(.text(active, area)) }
        case .measure:
            drag == nil ? holdDistance() : holdBounds()
        case .reference: break
        }
    }

    /// While dragging, Space moves the selection. Otherwise it goes from areas to windows and back.
    func holdSpace(_ isDown: Bool) {
        if var drag {
            drag.grip = isDown ? drag.end : nil
            self.drag = drag
        } else if isDown, press == nil {
            select(mode == .window ? .area : .window)
        }
    }

    // MARK: - Keyboard and bar

    func press(_ key: Key, modifiers: NSEvent.ModifierFlags = []) {
        switch key {
        case .escape: cancel()
        case .confirm: confirm(isPrivate: modifiers.contains(.control))
        case .delete: mode == .reference ? removeReference() : removeLastLayer()
        case let .arrow(dx, dy): nudge(dx: dx, dy: dy)
        case .character("m"): select(mode == .measure ? .area : .measure)
        case .character("s"): select(mode == .scroll ? .area : .scroll)
        case .character("t") where request == nil: select(mode == .text ? .area : .text)
        case .character("v") where mode != .measure: select(medium == .video ? .photo : .video)
        case .character("r"): repeatLastArea(isPrivate: modifiers.contains(.control))
        case .character("u"): changeUnit()
        case .character("c"): if let hoveredColor { copy(hoveredColor) }
        case .character("h"): addGuide(.horizontal)
        case .character("v"): addGuide(.vertical)
        case .character("d") where mode == .reference: changeReference { $0.showsDifference.toggle() }
        case .character("-"): zoomReference(by: -1)
        case .character("="), .character("+"): zoomReference(by: 1)
        case .character("["): changeTolerance(by: -2)
        case .character("]"): changeTolerance(by: 2)
        case .character: break
        }
    }

    /// A dp has no fixed size on screen, so it needs a scale first. Choosing it again changes that scale.
    func select(_ unit: Ruler.Unit) {
        isSettingScale = unit == .dp && (self.unit == .dp || pixelsPerDp == nil)
        if !isSettingScale { self.unit = unit }
    }

    /// Finds the size of a dp from the real length of the last measurement.
    func setScale(length: Double) {
        guard let lastLength, let ruler = Ruler(unit: .dp, pixels: lastLength, knownLength: length) else { return }
        pixelsPerDp = ruler.pixelsPerUnit
        Self.lastPixelsPerDp = pixelsPerDp
        unit = .dp
        isSettingScale = false
    }

    /// Puts a picture in the middle of the display, one picture pixel for each screen pixel.
    func paste(_ image: CGImage) {
        guard let active else { return }
        let center = CGPoint(x: active.bounds.width / 2, y: active.bounds.height / 2)
        reference = Reference(
            image: image, displayID: active.id,
            origin: PixelPoint(x: Int(center.x) - image.width / 2, y: Int(center.y) - image.height / 2)
        )
        select(.reference)
    }

    func changeReference(_ change: (inout Reference) -> Void) {
        guard var reference else { return }
        change(&reference)
        self.reference = reference
    }

    func removeReference() {
        reference = nil
        if mode == .reference { select(.area) }
    }

    func select(_ mode: Mode) {
        guard mode != .reference || reference != nil else { return }
        stopGesture()
        isSettingScale = false
        if recordsDisplay, let activeID { selections[activeID] = Self.lastRecordedAreas[activeID] }
        self.mode = mode
        if !mode.allowsVideo {
            medium = .photo
            isShowingOptions = false
        }
        if mode == .text { readTexts() }
        if mode == .measure { Task { await prepare() } }
    }

    /// The display under the pointer first, since that is where the words to copy are.
    private func readTexts() {
        guard reading == nil else { return }
        let waiting = displays.filter { $0.id == activeID } + displays.filter { $0.id != activeID }
        reading = Task { [weak self, read] in
            for display in waiting {
                let text = try? await read(display.image)
                self?.texts[display.id] = text
            }
        }
    }

    /// A command only ever asks for a picture.
    func select(_ medium: Medium) {
        guard request == nil else { return }
        stopGesture()
        self.medium = medium
        if !mode.allowsVideo, medium == .video || mode != .scroll { select(.area) }
    }

    /// Brings what is selected into a shape that was chosen after it.
    func reshapeSelection() {
        guard let selection, let active, !recordsDisplay else { return }
        let size: (width: Int, height: Int)
        if let fixed = sizeThatFits {
            size = fixed
        } else if let ratio = shape.ratio {
            let width = min(Double(selection.width), Double(active.bounds.height) * ratio)
            size = (Int(width.rounded()), Int((width / ratio).rounded()))
        } else {
            return
        }
        selections[active.id] = PixelRect(
            x: selection.x + (selection.width - size.width) / 2, y: selection.y + (selection.height - size.height) / 2,
            width: size.width, height: size.height
        ).clamped(to: active.bounds)
    }

    /// Takes the picture at once. A video still waits, because its options may need a change.
    func selectDisplay() {
        guard medium == .video, let active else { return captureDisplay() }
        select(.area)
        selections[active.id] = active.bounds
    }

    func captureDisplay(isPrivate: Bool = false) {
        guard let active else { return }
        capture(active.bounds, isPrivate: isPrivate)
    }

    /// Captures exactly what was measured, or the whole display when nothing is.
    func confirm(isPrivate: Bool = false) {
        guard let active else { return }
        if let selection {
            capture(selection, isPrivate: isPrivate)
        } else if let chosenWindow {
            record(.window(chosenWindow), over: chosenWindow.frame, isPrivate: isPrivate)
        } else if let measured = measuredBounds {
            onOutcome?(.area(active, measured, layers: [], ruler: ruler, isPrivate: isPrivate))
        } else if let window = proposal?.window {
            onOutcome?(.window(active, window, layers: [], ruler: ruler, isPrivate: isPrivate))
        } else if let proposal {
            capture(proposal.rect, isPrivate: isPrivate)
        } else if mode == .text {
            onOutcome?(.text(active, active.bounds))
        } else if mode == .area || mode == .window || mode == .measure {
            captureDisplay(isPrivate: isPrivate)
        }
    }

    // MARK: - Private

    /// The first press abandons the gesture in progress and only the next one closes the stage.
    private func cancel() {
        if drag != nil || press != nil {
            if let adjustment, let activeID { selections[activeID] = adjustment.original }
            stopGesture()
        } else if isShowingOptions {
            isShowingOptions = false
        } else if isSettingScale {
            isSettingScale = false
        } else {
            onOutcome?(.cancelled)
        }
    }

    private func stopGesture() {
        drag = nil
        press = nil
        adjustment = nil
    }

    private func record(_ target: RecordingTarget, over rect: PixelRect, isPrivate: Bool) {
        guard let active else { return }
        onOutcome?(.record(active, target, layers: heldLayers(in: rect), ruler: ruler, isPrivate: isPrivate))
    }

    private func adjusted(_ adjustment: Adjustment, dx: Int, dy: Int) -> PixelRect {
        let original = adjustment.original
        guard let bounds = active?.bounds else { return original }
        guard !adjustment.edges.isEmpty else {
            return PixelRect(
                x: min(max(original.x + dx, 0), bounds.width - original.width),
                y: min(max(original.y + dy, 0), bounds.height - original.height),
                width: original.width, height: original.height
            )
        }
        func moved(_ side: Int, by step: Int, _ edge: Edges, upTo end: Int) -> Int {
            adjustment.edges.contains(edge) ? min(max(side + step, 0), end) : side
        }
        // Going past the opposite side turns the area around instead of losing it.
        let start = PixelPoint(
            x: moved(original.x, by: dx, .left, upTo: bounds.width), y: moved(original.y, by: dy, .top, upTo: bounds.height)
        )
        let end = PixelPoint(
            x: moved(original.maxX, by: dx, .right, upTo: bounds.width), y: moved(original.maxY, by: dy, .bottom, upTo: bounds.height)
        )
        guard let ratio = shape.ratio else { return PixelRect(from: start, to: end) }
        return held(PixelRect(from: start, to: end), pulledBy: adjustment.edges, start: start, end: end, ratio: ratio, in: bounds)
    }

    /// A corner pulls the area from the opposite one. A side pulls it from the middle of the opposite one, so that it grows to
    /// both sides of it.
    private func held(
        _ rect: PixelRect, pulledBy edges: Edges, start: PixelPoint, end: PixelPoint, ratio: Double, in bounds: PixelRect
    ) -> PixelRect {
        let isWide = !edges.isDisjoint(with: [.left, .right]), isHigh = !edges.isDisjoint(with: [.top, .bottom])
        if isWide, isHigh {
            let anchor = PixelPoint(x: edges.contains(.left) ? end.x : start.x, y: edges.contains(.top) ? end.y : start.y)
            let corner = PixelPoint(x: edges.contains(.left) ? start.x : end.x, y: edges.contains(.top) ? start.y : end.y)
            return PixelRect(from: anchor, to: corner, ratio: ratio, within: bounds)
        }
        let room = min(Double(bounds.width), Double(bounds.height) * ratio)
        let width = min(isWide ? Double(rect.width) : Double(rect.height) * ratio, room)
        let size = (width: Int(width.rounded()), height: Int((width / ratio).rounded()))
        let x = isHigh ? rect.x + (rect.width - size.width) / 2 : edges.contains(.left) == (start.x < end.x) ? rect.maxX - size.width : rect.x
        let y = isWide ? rect.y + (rect.height - size.height) / 2 : edges.contains(.top) == (start.y < end.y) ? rect.maxY - size.height : rect.y
        return PixelRect(x: x, y: y, width: size.width, height: size.height).clamped(to: bounds)
    }

    private func capture(_ rect: PixelRect, isPrivate: Bool) {
        guard let active else { return }
        if medium == .video {
            if rect != active.bounds { Self.lastRecordedAreas[active.id] = rect }
            return record(.area(rect), over: rect, isPrivate: isPrivate)
        }
        Self.lastAreas[active.id] = rect
        onOutcome?(.area(active, rect, layers: heldLayers(in: rect), ruler: ruler, isPrivate: isPrivate))
    }

    /// Measurements that touch the captured rectangle go along with it as editable layers, and stay on the screen in a recording.
    private func heldLayers(in rect: PixelRect) -> [Layer] {
        guard let active else { return [] }
        let renderer = ShotRenderer(scale: active.scale)
        return (layers[active.id] ?? []).cropped(to: rect, renderer: renderer, canvas: active.bounds.cgRect)
    }

    private func repeatLastArea(isPrivate: Bool) {
        let areas = medium == .video ? Self.lastRecordedAreas : Self.lastAreas
        guard let active, let rect = areas[active.id]?.intersection(active.bounds) else { return }
        capture(rect, isPrivate: isPrivate)
    }

    private func holdDistance() {
        guard let span = liveSpan else { return }
        add(.distance(across: span, along: keptAxis))
    }

    private func holdBounds() {
        guard let drag, let active, let rect = drag.rect.intersection(active.bounds) else { return }
        add(.bounds(drag.snaps ? detector(active.id)?.object(in: rect) ?? rect : rect))
        updateContrast()
    }

    private func addGuide(_ axis: EdgeDetector.Axis) {
        guard mode == .measure, let pointer, let activeID else { return }
        let position = detector(activeID)?.guidePosition(axis, near: pointer)
        add(.guide(axis, position: position ?? (axis == .horizontal ? pointer.y : pointer.x)))
    }

    private func add(_ content: Layer.Content) {
        guard let activeID else { return }
        layers[activeID, default: []].append(Layer(content: content, accent: .current))
    }

    private func changeUnit() {
        switch unit {
        case .px: select(.pt)
        case .pt: select(pixelsPerDp == nil ? .px : .dp)
        case .dp: select(.px)
        }
    }

    private func removeLastLayer() {
        guard let activeID, layers[activeID]?.isEmpty == false else { return }
        layers[activeID]?.removeLast()
        updateContrast()
    }

    private func updateContrast() {
        contrast = activeID.flatMap { id in measuredBounds.flatMap { buffers[id]?.contrast(of: $0) } }
    }

    private func changeTolerance(by step: Int) {
        let range = EdgeDetector.toleranceRange
        tolerance = min(max(tolerance + step, range.lowerBound), range.upperBound)
    }

    private func zoomReference(by step: Int) {
        changeReference { reference in
            let index = (Reference.zooms.firstIndex(of: reference.zoom) ?? 2) + step
            guard Reference.zooms.indices.contains(index) else { return }
            reference.zoom = Reference.zooms[index]
        }
    }

    private func nudge(dx: Int, dy: Int) {
        if mode == .reference {
            changeReference { $0.origin = PixelPoint(x: $0.origin.x + dx, y: $0.origin.y + dy) }
        }
        if drag == nil, let selection, let activeID {
            selections[activeID] = adjusted(Adjustment(edges: [], original: selection), dx: dx, dy: dy)
        }
        guard let drag, let active else { return }
        self.drag?.end = PixelPoint(
            x: min(max(drag.end.x + dx, 0), active.bounds.width),
            y: min(max(drag.end.y + dy, 0), active.bounds.height)
        )
    }

    private func detector(_ id: CGDirectDisplayID) -> EdgeDetector? {
        buffers[id].map { EdgeDetector(buffer: $0, tolerance: tolerance) }
    }

    /// The pixel under the pointer.
    private func pixel(_ location: CGPoint) -> PixelPoint {
        guard let bounds = active?.bounds else { return PixelPoint(x: 0, y: 0) }
        return PixelPoint(
            x: min(max(Int(location.x.rounded(.down)), 0), bounds.width - 1),
            y: min(max(Int(location.y.rounded(.down)), 0), bounds.height - 1)
        )
    }

    /// The closest line between pixels, so a selection can reach the last row and column.
    private func edge(_ location: CGPoint) -> PixelPoint {
        guard let bounds = active?.bounds else { return PixelPoint(x: 0, y: 0) }
        return PixelPoint(
            x: min(max(Int(location.x.rounded()), 0), bounds.width),
            y: min(max(Int(location.y.rounded()), 0), bounds.height)
        )
    }
}
