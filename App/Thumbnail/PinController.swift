import AppKit
import AVFoundation
import Carbon.HIToolbox
import Observation
import PixelKit

/// Keeps captures floating above other windows. Drag to move, scroll to fade, Esc or double-click to close.
@Observable
final class PinController {
    private var panels: Set<PinPanel> = []

    var isEmpty: Bool { panels.isEmpty }
    /// Whether some of them can't be reached with the pointer, so that only the menu bar brings them back.
    private(set) var letClicksThrough = false

    func pin(_ image: CGImage, scale: CGFloat, on screen: NSScreen?) {
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let view = NSImageView(image: NSImage(cgImage: image, size: size))
        view.imageScaling = .scaleProportionallyUpOrDown
        show(PinPanel(view, size: size, title: String(localized: "Pinned screenshot"), on: screen ?? NSScreen.main))
    }

    /// Repeats without sound, like the GIF it often stands in for.
    func pin(_ movie: URL, of record: ShotRecord, on screen: NSScreen?) {
        let size = CGSize(width: CGFloat(record.pixelWidth) / record.scale, height: CGFloat(record.pixelHeight) / record.scale)
        let view = LoopingMovieView(movie)
        show(PinPanel(view, size: size, title: String(localized: "Pinned recording"), on: screen ?? NSScreen.main))
    }

    func takeClicks() { panels.forEach { $0.letsClicksThrough = false } }
    func closeAll() { panels.forEach { $0.closePin() } }

    private func show(_ panel: PinPanel) {
        panel.onChange = { [weak self] in self?.update() }
        panel.onCloseAll = { [weak self] in self?.closeAll() }
        panels.insert(panel)
        panel.makeKeyAndOrderFront(nil)
    }

    private func update() {
        panels = panels.filter(\.isVisible)
        letClicksThrough = panels.contains(where: \.letsClicksThrough)
    }
}

final class PinPanel: NSPanel {
    var onChange: (() -> Void)?
    var onCloseAll: (() -> Void)?
    /// How large it is on the screen it came from.
    private let actualSize: CGSize
    private static let opacities: [CGFloat] = [0.25, 0.5, 0.75, 1]

    /// Lays the picture over an app that goes on being used, such as a design over the page that should look like it.
    var letsClicksThrough = false {
        didSet {
            ignoresMouseEvents = letsClicksThrough
            onChange?()
        }
    }

    init(_ view: NSView, size: CGSize, title: String, on screen: NSScreen?) {
        actualSize = size
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let fit = min(1, area.width * 0.8 / size.width, area.height * 0.8 / size.height)
        let size = CGSize(width: size.width * fit, height: size.height * fit)
        // On whole points, because a picture between two pixels is blurred.
        let origin = CGPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded())
        super.init(
            contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        contentAspectRatio = size
        minSize = CGSize(width: 40, height: 40)
        contentView = view
        setAccessibilityLabel(title)
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_: Any?) { closePin() }

    override func mouseUp(with event: NSEvent) {
        if event.clickCount == 2 { closePin() } else { super.mouseUp(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let contentView else { return }
        NSMenu.popUpContextMenu(menu(), with: event, for: contentView)
    }

    override func scrollWheel(with event: NSEvent) { setOpacity(alphaValue + event.scrollingDeltaY * 0.01) }

    /// The arrows line it up with what is under it.
    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch Int(event.keyCode) {
        case kVK_LeftArrow: move(dx: -step, dy: 0)
        case kVK_RightArrow: move(dx: step, dy: 0)
        case kVK_UpArrow: move(dx: 0, dy: step)
        case kVK_DownArrow: move(dx: 0, dy: -step)
        default:
            switch event.charactersIgnoringModifiers {
            case "l": letsClicksThrough = true
            case "0": showActualSize()
            default: super.keyDown(with: event)
            }
        }
    }

    func setOpacity(_ value: CGFloat) { alphaValue = min(1, max(0.2, value)) }

    func move(dx: CGFloat, dy: CGFloat) { setFrameOrigin(CGPoint(x: frame.minX + dx, y: frame.minY + dy)) }

    /// Around its middle, because that is what people look at.
    func showActualSize() {
        setFrame(CGRect(
            x: (frame.midX - actualSize.width / 2).rounded(), y: (frame.midY - actualSize.height / 2).rounded(),
            width: actualSize.width, height: actualSize.height
        ), display: true)
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(MenuAction.item(String(localized: "Let Clicks Through"), key: "l") { [weak self] in self?.letsClicksThrough = true })
        menu.addItem(MenuAction.item(String(localized: "Actual Size"), key: "0") { [weak self] in self?.showActualSize() })
        menu.addItem(.sectionHeader(title: String(localized: "Opacity")))
        for opacity in Self.opacities {
            let title = Double(opacity).formatted(.percent)
            menu.addItem(MenuAction.item(title, isOn: abs(alphaValue - opacity) < 0.01) { [weak self] in self?.setOpacity(opacity) })
        }
        menu.addItem(.separator())
        menu.addItem(MenuAction.item(String(localized: "Close"), key: "\u{1b}") { [weak self] in self?.closePin() })
        menu.addItem(MenuAction.item(String(localized: "Close All")) { [weak self] in self?.onCloseAll?() })
        return menu
    }

    func closePin() {
        orderOut(nil)
        onChange?()
    }
}

private final class LoopingMovieView: NSView {
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper

    init(_ movie: URL) {
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: movie))
        super.init(frame: .zero)
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        self.layer = layer
        wantsLayer = true
        player.isMuted = true
        player.play()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var mouseDownCanMoveWindow: Bool { true }
}
