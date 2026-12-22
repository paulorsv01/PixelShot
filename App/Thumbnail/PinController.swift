import AppKit
import AVFoundation
import PixelKit

/// Keeps captures floating above other windows. Drag to move, scroll to fade, Esc or double-click to close.
final class PinController {
    private var panels: Set<PinPanel> = []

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

    private func show(_ panel: PinPanel) {
        panel.onClose = { [weak self] in self?.panels.remove($0) }
        panels.insert(panel)
        panel.makeKeyAndOrderFront(nil)
    }
}

private final class PinPanel: NSPanel {
    var onClose: ((PinPanel) -> Void)?

    init(_ view: NSView, size: CGSize, title: String, on screen: NSScreen?) {
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let fit = min(1, area.width * 0.8 / size.width, area.height * 0.8 / size.height)
        let size = CGSize(width: size.width * fit, height: size.height * fit)
        let origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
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

    override func scrollWheel(with event: NSEvent) {
        alphaValue = min(1, max(0.2, alphaValue + event.scrollingDeltaY * 0.01))
    }

    private func closePin() {
        orderOut(nil)
        onClose?(self)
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
