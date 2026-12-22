import AppKit
import PixelKit

/// Keeps captures floating above other windows. Drag to move, scroll to fade, Esc or double-click to close.
final class PinController {
    private var panels: Set<PinPanel> = []

    func pin(_ image: CGImage, scale: CGFloat, on screen: NSScreen?) {
        let panel = PinPanel(image: image, scale: scale, on: screen ?? NSScreen.main)
        panel.onClose = { [weak self] in self?.panels.remove($0) }
        panels.insert(panel)
        panel.makeKeyAndOrderFront(nil)
    }
}

private final class PinPanel: NSPanel {
    var onClose: ((PinPanel) -> Void)?

    init(image: CGImage, scale: CGFloat, on screen: NSScreen?) {
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let fit = min(1, area.width * 0.8 / size.width, area.height * 0.8 / size.height)
        size = CGSize(width: size.width * fit, height: size.height * fit)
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
        let view = NSImageView(image: NSImage(cgImage: image, size: size))
        view.imageScaling = .scaleProportionallyUpOrDown
        contentView = view
        setAccessibilityLabel(String(localized: "Pinned screenshot"))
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
