import AppKit
import Observation
import PixelKit
import SwiftUI

/// Who talks, over what is being recorded. An area is recorded with it on the screen. A window gets it once it is done,
/// from a movie of its own, because nothing that floats over a window is part of it. Before the recording it is a part of the
/// frozen screen, which covers every panel.
@Observable
final class CameraBubble {
    /// Off for a moment, without ending anything.
    private(set) var isShown = true
    /// False once it was unplugged. A recording goes on without it.
    private(set) var isConnected = true
    /// Fills the whole recording, for when nothing else matters.
    private(set) var fillsArea = false
    private(set) var look: CameraLook

    @ObservationIgnored var onChange: ((CameraLook) -> Void)?
    @ObservationIgnored var onLoss: (() -> Void)?
    @ObservationIgnored private let feed: any CameraFeed
    /// What gets recorded, in AppKit's global coordinates.
    @ObservationIgnored var area: CGRect
    @ObservationIgnored private let panel: FloatingPanel
    @ObservationIgnored private let view: CameraBubbleView
    /// The frozen screen, while it is there.
    @ObservationIgnored private weak var stage: NSView?
    @ObservationIgnored private var isOnStage = false
    @ObservationIgnored private var clock: (() -> TimeInterval)?
    @ObservationIgnored private var movie: (url: URL, startedAt: ContinuousClock.Instant)?
    @ObservationIgnored private var lead: TimeInterval = 0
    @ObservationIgnored private(set) var track = CameraTrack()

    private static let moveDuration: TimeInterval = 0.3

    init(_ feed: any CameraFeed, look: CameraLook, over area: CGRect) {
        self.feed = feed
        self.look = look
        self.area = area
        feed.isMirrored = look.isMirrored
        view = CameraBubbleView(feed.layer)
        panel = FloatingPanel(frame: area, content: Color.clear)
        panel.contentView = view
        panel.setFrame(screenFrame, display: false)
        view.roundness = roundness
        view.isWithMenu = true
        view.onDrag = { [weak self] in self?.drag(to: $0) }
        view.onDrop = { [weak self] in self.map { $0.onChange?($0.look) } }
        view.onDoubleClick = { [weak self] in self?.toggleFill() }
        view.makeMenu = { [weak self] in self?.menu() }
        feed.onLoss = { [weak self] in
            self?.isConnected = false
            self?.setShown(false)
            self?.onLoss?()
        }
    }

    var windowID: CGWindowID { CGWindowID(panel.windowNumber) }

    /// Turns the camera on and returns once it has a picture, because nobody wants to see a black hole.
    func start() async throws { try await feed.start() }

    func open() async throws {
        try await start()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        animate { panel.animator().alphaValue = 1 }
    }

    // MARK: - On the frozen screen

    /// Puts it where the recording will have it, under the controls that are there.
    func show(on stage: NSView, below controls: NSView) {
        isOnStage = true
        if stage !== self.stage {
            self.stage = stage
            view.isWithMenu = false
            view.alphaValue = 0
            stage.addSubview(view, positioned: .below, relativeTo: controls)
        }
        view.frame = target
        guard view.isHidden || view.alphaValue == 0, isShown else { return }
        view.isHidden = false
        animate { view.animator().alphaValue = 1 }
    }

    /// While another area is being chosen.
    func hideOnStage() { if isOnStage { view.isHidden = true } }

    /// Goes on over the live screen, in the same place.
    func leaveStage() {
        guard isOnStage || !panel.isVisible else { return }
        isOnStage = false
        stage = nil
        view.isWithMenu = true
        view.isHidden = false
        view.alphaValue = 1
        panel.contentView = view
        panel.setFrame(screenFrame, display: true)
        panel.alphaValue = isShown ? 1 : 0
        panel.orderFrontRegardless()
    }

    /// Makes a movie of the camera, for a recording that can't see the bubble.
    func record(in folder: URL) async throws {
        let url = folder.appending(path: "camera.mov")
        try await feed.record(to: url)
        movie = (url, .now)
    }

    /// `clock` is the time in the recording, which starts now.
    func start(clock: @escaping () -> TimeInterval) {
        self.clock = clock
        lead = (movie?.startedAt.duration(to: .now) ?? .zero) / .seconds(1) - clock()
        track.move(to: placement, at: 0)
    }

    func pause() { if movie != nil { feed.pauseMovie() } }
    func resume() { if movie != nil { feed.resumeMovie() } }

    /// What to write into the recording. Nil when it already is there.
    func finishedMovie() async -> MovieFile.Camera? {
        guard let movie else { return nil }
        await feed.finishMovie()
        return MovieFile.Camera(url: movie.url, lead: lead, track: track)
    }

    func close() {
        if isOnStage { view.removeFromSuperview() }
        panel.orderOut(nil)
        guard let movie else { return feed.stop() }
        Task { [feed] in
            await feed.finishMovie()
            feed.stop()
            try? FileManager.default.removeItem(at: movie.url)
        }
    }

    // MARK: - Changing it

    func toggleShown() { setShown(!isShown) }

    private func setShown(_ isShown: Bool) {
        guard isShown != self.isShown else { return }
        self.isShown = isShown
        panel.ignoresMouseEvents = !isShown
        note(over: Self.moveDuration)
        let opacity: CGFloat = isShown ? 1 : 0
        animate { if isOnStage { view.animator().alphaValue = opacity } else { panel.animator().alphaValue = opacity } }
    }

    func toggleFill() {
        fillsArea.toggle()
        place()
    }

    /// `origin` is the lower left corner on the screen.
    func drag(to origin: CGPoint) {
        guard !fillsArea else { return }
        let height = look.frame(in: area.size).height
        look.move(to: CGPoint(x: origin.x - area.minX, y: area.maxY - origin.y - height), in: area.size)
        if isOnStage { view.frame = target } else { panel.setFrameOrigin(screenFrame.origin) }
        note(over: 0)
    }

    func change(_ change: (inout CameraLook) -> Void) {
        change(&look)
        feed.isMirrored = look.isMirrored
        onChange?(look)
        place()
    }

    private func place() {
        note(over: Self.moveDuration)
        animate { if isOnStage { view.animator().frame = target } else { panel.animator().setFrame(screenFrame, display: true) } }
        view.setRoundness(roundness, over: Self.moveDuration)
    }

    private func animate(_ changes: () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.moveDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            changes()
        }
    }

    private func note(over duration: TimeInterval) {
        guard let clock else { return }
        track.move(to: placement, at: clock(), over: duration)
    }

    // MARK: - Where it is

    /// From the top-left of the area.
    private var frame: CGRect { fillsArea ? CGRect(origin: .zero, size: area.size) : look.frame(in: area.size) }
    private var roundness: CGFloat { fillsArea ? 0 : look.roundness }

    var screenFrame: CGRect {
        CGRect(x: area.minX + frame.minX, y: area.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    /// The same in the view of the frozen screen.
    private var target: CGRect {
        guard let stage, let window = stage.window else { return .zero }
        return stage.convert(window.convertFromScreen(screenFrame), from: nil)
    }

    private var placement: CameraTrack.Placement {
        .init(
            frame: CGRect(
                x: frame.minX / area.width, y: frame.minY / area.height, width: frame.width / area.width, height: frame.height / area.height
            ),
            roundness: roundness, opacity: isShown ? 1 : 0, isMirrored: look.isMirrored
        )
    }

    // MARK: - Menu

    /// Not part of a recording, because only the bubble is let into it.
    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(MenuAction.item(String(localized: "Fill the Recording"), isOn: fillsArea) { [weak self] in self?.toggleFill() })
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: String(localized: "Size")))
        for size in CameraLook.Size.allCases {
            menu.addItem(MenuAction.item(String(localized: size.title), isOn: look.size == size) { [weak self] in self?.change { $0.size = size } })
        }
        menu.addItem(.sectionHeader(title: String(localized: "Shape")))
        for shape in CameraLook.Shape.allCases {
            menu.addItem(MenuAction.item(String(localized: shape.title), isOn: look.shape == shape) { [weak self] in self?.change { $0.shape = shape } })
        }
        menu.addItem(.separator())
        menu.addItem(MenuAction.item(String(localized: "Mirror the Picture"), isOn: look.isMirrored) { [weak self] in
            self?.change { $0.isMirrored.toggle() }
        })
        return menu
    }
}

extension CameraLook.Size {
    var title: LocalizedStringResource {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }
}

extension CameraLook.Shape {
    var title: LocalizedStringResource {
        switch self {
        case .circle: "Circle"
        case .rectangle: "Rectangle"
        }
    }
}

final class CameraBubbleView: NSView {
    var onDrag: ((CGPoint) -> Void)?
    var onDrop: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var makeMenu: (() -> NSMenu?)?
    /// The frozen screen would cover it.
    var isWithMenu = false {
        didSet {
            toolTip = isWithMenu ? String(localized: "Drag to move it, double-click to fill the recording, right-click for more")
                : String(localized: "Drag to move it, double-click to fill the recording")
        }
    }
    var roundness: CGFloat = 0.5 { didSet { needsLayout = true } }
    private let picture: CALayer
    /// Where the bubble was picked up.
    private var grip: CGPoint?

    init(_ picture: CALayer) {
        self.picture = picture
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(picture)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Camera"))
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        layer?.cornerRadius = roundness * min(bounds.width, bounds.height)
        CATransaction.commit()
    }

    /// Together with the size of the window, which changes step by step.
    func setRoundness(_ new: CGFloat, over duration: TimeInterval) {
        guard new != roundness else { return }
        let old = roundness
        Task {
            let start = ContinuousClock.now
            while true {
                let part = min(start.duration(to: .now) / .seconds(duration), 1)
                roundness = old + (new - old) * part
                if part == 1 { break }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func menu(for _: NSEvent) -> NSMenu? { makeMenu?() }
    override func rightMouseDown(with event: NSEvent) { if isWithMenu { super.rightMouseDown(with: event) } }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { return onDoubleClick?() ?? () }
        grip = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with _: NSEvent) {
        guard let grip else { return }
        let mouse = NSEvent.mouseLocation
        onDrag?(CGPoint(x: mouse.x - grip.x, y: mouse.y - grip.y))
    }

    override func mouseUp(with _: NSEvent) {
        if grip != nil { onDrop?() }
        grip = nil
    }
}
