import AppKit
import Observation
import PixelKit

/// The frozen screen: what is under the pointer, what is selected and what has been measured.
/// Views forward events here and draw the result, so the whole interaction runs without a window.
@Observable
final class StageModel {
    enum Mode: Equatable {
        case area, window, scroll, measure, reference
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
        var isSquare = false
        /// Set while Space is held, when the whole selection follows the pointer.
        var grip: PixelPoint?

        var rect: PixelRect {
            guard isSquare else { return PixelRect(from: start, to: end) }
            let side = max(abs(end.x - start.x), abs(end.y - start.y))
            let corner = PixelPoint(
                x: start.x + (end.x < start.x ? -side : side), y: start.y + (end.y < start.y ? -side : side)
            )
            return PixelRect(from: start, to: corner)
        }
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
    /// The last scale set for dp, since it stays right while the measured device keeps its size on screen.
    static var lastPixelsPerDp: Double?

    let displays: [FrozenDisplay]
    let request: Request?
    private(set) var mode: Mode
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
    private(set) var buffers: [CGDirectDisplayID: PixelBuffer] = [:]
    /// Where the mouse went down. It becomes a drag only after moving far enough to be on purpose.
    @ObservationIgnored private var press: (point: PixelPoint, snaps: Bool)?
    /// Where the reference was when the drag that moves it began.
    @ObservationIgnored private var referenceStart: PixelPoint?
    private static let dragThreshold: CGFloat = 4

    init(displays: [FrozenDisplay], mode: Mode, request: Request? = nil) {
        self.displays = displays
        self.mode = mode
        self.request = request
        activeID = request?.proposal?.displayID ?? displays.first?.id
    }

    /// Reads the pixels off the main actor. Measuring starts to work as soon as each display is ready.
    func prepare() async {
        for display in displays {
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

    /// The rectangle a click or the end of the current drag would use.
    var highlight: PixelRect? {
        guard let active else { return nil }
        if let drag { return drag.rect }
        if let proposal { return proposal.rect.intersection(active.bounds) }
        return hoveredWindow?.frame.intersection(active.bounds)
    }

    var liveSpan: EdgeSpan? {
        guard mode == .measure, drag == nil, let pointer, let activeID else { return nil }
        return detector(activeID)?.span(at: pointer)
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
        guard drag == nil else { return }
        activeID = id
        pointer = pixel(location)
    }

    func pointerExited(_ id: CGDirectDisplayID) {
        if activeID == id, drag == nil { pointer = nil }
    }

    func pointerDown(at location: CGPoint, on id: CGDirectDisplayID, modifiers: NSEvent.ModifierFlags) {
        activeID = id
        pointer = pixel(location)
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
        if drag == nil {
            let distance = hypot(CGFloat(end.x - press.point.x), CGFloat(end.y - press.point.y))
            guard distance >= Self.dragThreshold * active.scale else { return }
            drag = Drag(start: press.point, end: end, snaps: press.snaps)
        }
        drag?.isSquare = modifiers.contains(.shift)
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
            referenceStart = nil
        }
        guard press != nil, let active else { return }
        let isPrivate = modifiers.contains(.control)
        switch mode {
        case .area, .window:
            if let rect = drag?.rect.intersection(active.bounds) {
                capture(rect, isPrivate: isPrivate)
            } else if drag == nil, let window = hoveredWindow {
                onOutcome?(.window(active, window, layers: heldLayers(in: window.frame), ruler: ruler, isPrivate: isPrivate))
            }
        case .scroll:
            if let rect = drag?.rect.intersection(active.bounds) { onOutcome?(.scroll(active, rect)) }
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
        case .character("r"): repeatLastArea(isPrivate: modifiers.contains(.control))
        case .character("u"): changeUnit()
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
        drag = nil
        press = nil
        isSettingScale = false
        self.mode = mode
    }

    func captureDisplay(isPrivate: Bool = false) {
        guard let active else { return }
        capture(active.bounds, isPrivate: isPrivate)
    }

    /// Captures exactly what was measured, or the whole display when nothing is.
    func confirm(isPrivate: Bool = false) {
        guard let active else { return }
        if let measured = measuredBounds {
            onOutcome?(.area(active, measured, layers: [], ruler: ruler, isPrivate: isPrivate))
        } else if let window = proposal?.window {
            onOutcome?(.window(active, window, layers: [], ruler: ruler, isPrivate: isPrivate))
        } else if let proposal {
            capture(proposal.rect, isPrivate: isPrivate)
        } else if mode == .area || mode == .window || mode == .measure {
            captureDisplay(isPrivate: isPrivate)
        }
    }

    // MARK: - Private

    /// The first press abandons the gesture in progress and only the next one closes the stage.
    private func cancel() {
        if drag != nil || press != nil {
            drag = nil
            press = nil
        } else if isSettingScale {
            isSettingScale = false
        } else {
            onOutcome?(.cancelled)
        }
    }

    private func capture(_ rect: PixelRect, isPrivate: Bool) {
        guard let active else { return }
        Self.lastAreas[active.id] = rect
        onOutcome?(.area(active, rect, layers: heldLayers(in: rect), ruler: ruler, isPrivate: isPrivate))
    }

    /// Measurements that touch the captured rectangle go along with it as editable layers.
    private func heldLayers(in rect: PixelRect) -> [Layer] {
        guard let active else { return [] }
        let renderer = ShotRenderer(scale: active.scale)
        return (layers[active.id] ?? []).cropped(to: rect, renderer: renderer, canvas: active.bounds.cgRect)
    }

    private func repeatLastArea(isPrivate: Bool) {
        guard let active, let rect = Self.lastAreas[active.id]?.intersection(active.bounds) else { return }
        capture(rect, isPrivate: isPrivate)
    }

    private func holdDistance() {
        guard let span = liveSpan else { return }
        add(.distance(across: span))
    }

    private func holdBounds() {
        guard let drag, let active, let rect = drag.rect.intersection(active.bounds) else { return }
        add(.bounds(drag.snaps ? detector(active.id)?.object(in: rect) ?? rect : rect))
    }

    private func addGuide(_ axis: EdgeDetector.Axis) {
        guard mode == .measure, let pointer, let activeID else { return }
        let position = detector(activeID)?.guidePosition(axis, near: pointer)
        add(.guide(axis, position: position ?? (axis == .horizontal ? pointer.y : pointer.x)))
    }

    private func add(_ content: Layer.Content) {
        guard let activeID else { return }
        layers[activeID, default: []].append(Layer(content: content))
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
