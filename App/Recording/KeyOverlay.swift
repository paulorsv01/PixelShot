import AppKit
import PixelKit
import SwiftUI

/// The pressed keys over what is being recorded. An area is recorded with them on it, and a window gets them once it is
/// done, because nothing that floats over a window is part of it.
final class KeyOverlay {
    private(set) var track = KeyTrack()
    private let panel: FloatingPanel
    private let picture = CALayer()
    private let shown: ShownKeys
    private let renderer: KeyLabelRenderer
    private var monitor: KeyMonitor?
    private var end: Task<Void, Never>?

    init(_ shown: ShownKeys, over area: CGRect, scale: CGFloat) {
        self.shown = shown
        renderer = KeyLabelRenderer(areaHeight: area.height, scale: scale)
        // As wide as the area, so that no label ever needs a larger window, which the recording wouldn't know.
        panel = FloatingPanel(
            frame: CGRect(x: area.minX, y: area.minY + renderer.margin, width: area.width, height: renderer.capHeight * 1.6),
            content: Color.clear
        )
        panel.ignoresMouseEvents = true
        panel.contentView?.wantsLayer = true
        picture.contentsScale = scale
        picture.contentsGravity = .bottom
        picture.opacity = 0
        picture.actions = ["contents": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
        panel.contentView?.layer?.addSublayer(picture)
        picture.frame = CGRect(origin: .zero, size: panel.frame.size)
        // The recorder only finds windows that are on the screen when it starts.
        panel.orderFrontRegardless()
    }

    var windowID: CGWindowID { CGWindowID(panel.windowNumber) }

    /// `clock` is the time in the video, or nil while it is paused.
    func start(clock: @escaping () -> TimeInterval?) {
        monitor = KeyMonitor(shown) { [weak self] press in
            if let self, let time = clock() { self.press(press, at: time) }
        }
    }

    func press(_ press: KeyTrack.Press, at time: TimeInterval) {
        track.press(press, at: time)
        show(track.label(at: time)?.label)
    }

    func stop() {
        monitor?.stop()
        monitor = nil
    }

    func close() {
        stop()
        end?.cancel()
        panel.orderOut(nil)
    }

    private func show(_ label: KeyTrack.Label?) {
        end?.cancel()
        picture.removeAllAnimations()
        guard let label, let image = renderer.image(of: label) else { return picture.opacity = 0 }
        picture.contents = image
        picture.opacity = 1
        end = Task { [picture] in
            try? await Task.sleep(for: .seconds(label.end - label.start - KeyTrack.fade))
            guard !Task.isCancelled else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = KeyTrack.fade
            picture.opacity = 0
            picture.add(fade, forKey: "fade")
        }
    }
}
