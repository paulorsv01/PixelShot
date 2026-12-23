import AppKit
import Observation
import PixelKit
import SwiftUI

/// Who talks, over what is being recorded. An area is recorded with it on the screen. A window gets it once it is done,
/// from a movie of its own, because nothing that floats over a window is part of it.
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
    @ObservationIgnored private let area: CGRect
    @ObservationIgnored private let panel: FloatingPanel
    @ObservationIgnored private let view: CameraBubbleView
    @ObservationIgnored private var clock: (() -> TimeInterval)?
    @ObservationIgnored private var movie: (url: URL, startedAt: ContinuousClock.Instant)?
    @ObservationIgnored private var lead: TimeInterval = 0
    @ObservationIgnored private(set) var track = CameraTrack()

    private static let moveDuration: TimeInterval = 0.3

    /// `area` is what gets recorded, in AppKit's global coordinates.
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

    /// Shows up with a picture and never as a black hole.
    func open() async throws {
        try await feed.start()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        animate { panel.animator().alphaValue = 1 }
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
        animate { panel.animator().alphaValue = isShown ? 1 : 0 }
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
        panel.setFrameOrigin(screenFrame.origin)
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
        animate { panel.animator().setFrame(screenFrame, display: true) }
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

private final class MenuAction: NSObject {
    private let perform: () -> Void

    private init(_ perform: @escaping () -> Void) { self.perform = perform }

    static func item(_ title: String, isOn: Bool, perform: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(perform)
        let item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: "")
        item.target = action
        // The item doesn't hold its target.
        item.representedObject = action
        item.state = isOn ? .on : .off
        return item
    }

    @objc private func run() { perform() }
}

private final class CameraBubbleView: NSView {
    var onDrag: ((CGPoint) -> Void)?
    var onDrop: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var makeMenu: (() -> NSMenu?)?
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
        toolTip = String(localized: "Drag to move it, double-click to fill the recording, right-click for more")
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
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { return onDoubleClick?() ?? () }
        grip = event.locationInWindow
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
