import AppKit
import Observation
import PixelKit
import SwiftUI

/// Draws and measures over what is being recorded, while the app under it goes on. An area is recorded with the drawings on the
/// screen. A window gets them once it is done, because nothing that floats over a window is part of it.
@Observable
final class ScreenDrawing {
    static let tools: [EditorModel.Tool] = [.measure, .freehand, .arrow, .rectangle, .counter, .text]
    /// The one of the last time.
    private static var lastTool = EditorModel.Tool.measure

    /// Works in pixels of the recording.
    let editor: EditorModel
    /// While true, the pointer and the keyboard draw. Otherwise they reach the app under the drawings.
    private(set) var isActive = false
    /// While Shift is down, a click keeps the longer side of a gap.
    var keepsLongerSide = false
    private var pointer: PixelPoint?
    /// Whether measuring has a picture of what is on the screen now, and not one from before.
    private(set) var canMeasure = false
    /// The last picture. The shade of a line depends on what is under it.
    private var pixels: PixelBuffer?

    @ObservationIgnored var onToggle: ((Bool) -> Void)?
    /// Colours are chosen once and stay for the next time.
    @ObservationIgnored var onStyle: ((Layer.Style) -> Void)?
    @ObservationIgnored private(set) var track = DrawingTrack()
    @ObservationIgnored private var clock: (() -> TimeInterval)?
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let takesKeyboard: Bool
    @ObservationIgnored private let sheet: FloatingPanel
    @ObservationIgnored private let sheetView: DrawingSheet
    /// Takes the pointer and the keyboard. It is another panel, so that it can go away and give the keyboard back without
    /// the drawings missing from the recording for a moment.
    @ObservationIgnored private var glass: FloatingPanel?
    @ObservationIgnored private var press: PixelPoint?
    @ObservationIgnored private var isDrawing = false
    @ObservationIgnored private var sight: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?

    /// What the drawings are over.
    struct Source {
        /// In AppKit's global coordinates.
        var area: CGRect
        /// The current picture, and another one whenever it changes.
        var pictures: () -> AsyncThrowingStream<CGImage, any Error>
        /// Where a window is now. Nil for an area, which stays where it is.
        var window: (() -> LiveWindow?)?
        /// Measuring needs to see the screen.
        var onFailure: (any Error) -> Void = { _ in }
    }

    /// Tests leave the keyboard to whoever is at the Mac.
    init(over image: CGImage, scale: CGFloat, document: ShotDocument, style: Layer.Style, source: Source, takesKeyboard: Bool = true) {
        self.source = source
        self.takesKeyboard = takesKeyboard
        editor = EditorModel(image: image, document: document, renderer: ShotRenderer(scale: scale), style: style)
        editor.look(at: nil)
        sheetView = DrawingSheet(scale: scale, size: CGSize(width: image.width, height: image.height))
        sheet = FloatingPanel(frame: source.area, content: Color.clear)
        sheet.contentView = sheetView
        sheet.ignoresMouseEvents = true
        // Under the camera and the controls, which have to stay within reach.
        sheet.level = Self.level
        // The recorder only finds windows that are on the screen when it starts.
        sheet.orderFrontRegardless()
        watch()
        if !document.layers.isEmpty {
            Task { [weak self] in
                let pixels = await Self.read(image)
                if let self, self.pixels == nil { self.pixels = pixels }
            }
        }
        if source.window != nil { follow() }
    }

    private static let level = NSWindow.Level(NSWindow.Level.statusBar.rawValue - 1)

    var windowID: CGWindowID { CGWindowID(sheet.windowNumber) }

    // MARK: - What is seen

    var drawing: Drawing {
        Drawing(layers: editor.document.layers, ruler: editor.document.ruler, live: live, accent: .current)
    }

    private var live: LiveMeasurement? {
        guard isActive, canMeasure, !isDrawing, editor.tool == .measure, let pointer, let span = editor.detector?.span(at: pointer) else { return nil }
        return LiveMeasurement(span, keeping: keepsLongerSide ? span.shorterAxis.other : span.shorterAxis, ruler: editor.document.ruler)
    }

    private func watch() {
        withObservationTracking {
            let drawing = drawing
            sheetView.show(drawing, over: pixels)
            if let clock { track.show(drawing, at: clock()) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.watch() }
        }
    }

    // MARK: - During the recording

    /// `clock` is the time in the video, for one that can't see the drawings.
    func start(clock: @escaping () -> TimeInterval) {
        self.clock = clock
        track.show(drawing, at: 0)
    }

    func close() {
        if isActive { toggle() }
        following?.cancel()
        sheet.orderOut(nil)
    }

    func toggle() {
        isActive.toggle()
        if isActive {
            editor.tool = Self.lastTool
            openGlass()
        } else {
            finishText()
            onStyle?(editor.style)
            pointer = nil
            press = nil
            isDrawing = false
            glass?.orderOut(nil)
            glass = nil
        }
        updateSight()
        onToggle?(isActive)
    }

    private func openGlass() {
        let glass = FloatingPanel(frame: sheet.frame, content: Color.clear)
        let view = DrawingGlass(self)
        glass.contentView = view
        glass.level = Self.level
        glass.takesKeyboard = takesKeyboard
        glass.acceptsMouseMovedEvents = true
        // Clicks fall through a window that has nothing in it. Nobody sees this much, and it isn't recorded.
        glass.backgroundColor = NSColor(white: 0, alpha: 0.01)
        glass.ignoresMouseEvents = false
        glass.initialFirstResponder = view
        glass.makeKeyAndOrderFront(nil)
        self.glass = glass
        view.noticePointer()
    }

    /// Looks at the screen only while there is something to measure on it.
    private func updateSight() {
        let isNeeded = isActive && editor.tool == .measure
        guard isNeeded != (sight != nil) else { return }
        sight?.cancel()
        sight = nil
        canMeasure = false
        editor.look(at: nil)
        guard isNeeded else { return }
        sight = Task { [weak self, source] in
            do {
                for try await picture in source.pictures() {
                    let pixels = await Self.read(picture)
                    guard !Task.isCancelled else { return }
                    self?.see(pixels)
                    // Something that moves changes all the time, and nobody measures that fast.
                    try await Task.sleep(for: .milliseconds(200))
                }
            } catch {
                if !Task.isCancelled { source.onFailure(error) }
            }
        }
    }

    private func see(_ pixels: PixelBuffer?) {
        editor.look(at: pixels)
        self.pixels = pixels
        canMeasure = pixels != nil
    }

    @concurrent private static func read(_ image: CGImage) async -> PixelBuffer? { PixelBuffer(image) }

    // MARK: - Over a window

    private func follow() {
        following = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if isActive || !editor.document.layers.isEmpty { follow(source.window?()) }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Goes where the window goes, and away while another app is in front of it.
    private func follow(_ window: LiveWindow?) {
        sheet.alphaValue = window.map { isActive || !$0.isCovered } == true ? 1 : 0
        guard let window, window.frame.origin != sheet.frame.origin || window.frame.height != sheet.frame.height else { return }
        for panel in [sheet, glass] { panel?.setFrameTopLeftPoint(CGPoint(x: window.frame.minX, y: window.frame.maxY)) }
    }

    // MARK: - Pointer

    /// In pixels of the recording.
    func pointerMoved(to point: CGPoint?) { pointer = point.map(pixel) }

    func pointerDown(at point: CGPoint) {
        // The click that ends a text only does that.
        if editor.editingID != nil { return finishText() }
        press = pixel(point)
        // A click measures too, so there only is something to drag once the pointer moves.
        if editor.tool != .measure { begin(at: point) }
    }

    func pointerDragged(to point: CGPoint, isConstrained: Bool = false) {
        guard let press else { return }
        pointer = pixel(point)
        if !isDrawing {
            guard hypot(point.x - CGFloat(press.x), point.y - CGFloat(press.y)) >= 4 * editor.renderer.scale else { return }
            begin(at: CGPoint(x: press.x, y: press.y))
        }
        // Without the pointer that points at it, nobody would see that an arrow was tied to something.
        editor.drag(to: point, constrained: isConstrained, attaching: false)
    }

    func pointerUp(isConstrained: Bool = false) {
        guard let press else { return }
        if !isDrawing { begin(at: CGPoint(x: press.x, y: press.y)) }
        editor.end(constrained: isConstrained)
        self.press = nil
        isDrawing = false
        // What was just drawn has no handles here.
        if editor.editingID == nil { editor.clearSelection() }
    }

    private func begin(at point: CGPoint) {
        isDrawing = true
        editor.begin(at: point)
    }

    private func pixel(_ point: CGPoint) -> PixelPoint {
        PixelPoint(
            x: min(max(Int(point.x.rounded(.down)), 0), editor.image.width - 1),
            y: min(max(Int(point.y.rounded(.down)), 0), editor.image.height - 1)
        )
    }

    // MARK: - Commands

    func choose(_ tool: EditorModel.Tool) {
        editor.tool = tool
        editor.clearSelection()
        Self.lastTool = tool
        updateSight()
    }

    func finishText() {
        editor.endText()
        editor.clearSelection()
    }

    func changeUnit() {
        let index = editor.rulers.firstIndex(of: editor.document.ruler) ?? 0
        editor.setRuler(editor.rulers[(index + 1) % editor.rulers.count])
    }
}
