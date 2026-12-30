import AppKit
import PixelKit
import SwiftUI

/// A panel over the live screen for work that goes on after the stage closes. It never takes the keyboard, which
/// stays with the app the user is working in, unless somebody has to write on it.
final class FloatingPanel: NSPanel {
    var takesKeyboard = false
    override var canBecomeKey: Bool { takesKeyboard }

    init(frame: CGRect, content: some View) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // Controls look disabled in a window without the keyboard.
        contentView = NSHostingView(rootView: content.environment(\.appearsActive, true))
    }

    /// Fades out and lets clicks through to what is under it, or comes back.
    func stepAside(_ isAside: Bool) {
        guard ignoresMouseEvents != isAside else { return }
        ignoresMouseEvents = isAside
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            animator().alphaValue = isAside ? 0 : 1
        }
    }

    /// The default keeps windows below the menu bar, which would shift what belongs exactly there.
    override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect { frameRect }

    /// A thin line around an area, outside of it.
    static func outline(_ area: CGRect) -> FloatingPanel {
        // The dark hairline keeps the bright one visible on a white page.
        let panel = FloatingPanel(
            frame: area.insetBy(dx: -2, dy: -2),
            content: Rectangle().strokeBorder(Color.ink.opacity(0.35))
                .overlay { Rectangle().strokeBorder(Color.accent).padding(1) }
        )
        panel.ignoresMouseEvents = true
        return panel
    }

    /// Darkens the screen around an area.
    static func shade(around area: CGRect, in screen: CGRect) -> FloatingPanel {
        let hole = CGRect(x: area.minX - screen.minX, y: screen.maxY - area.maxY, width: area.width, height: area.height)
        let panel = FloatingPanel(frame: screen, content: Path { path in
            path.addRect(CGRect(origin: .zero, size: screen.size))
            path.addRect(hole)
        }.fill(.black.opacity(0.3), style: FillStyle(eoFill: true)))
        panel.ignoresMouseEvents = true
        return panel
    }

    /// Centered under an area, or above it when there is no room, and otherwise over its lower end.
    static func frame(of size: CGSize, under area: CGRect, in screen: CGRect) -> CGRect {
        let gap: CGFloat = 12
        let x = min(max(area.midX - size.width / 2, screen.minX + gap), screen.maxX - size.width - gap)
        let y = if area.minY - gap - size.height >= screen.minY {
            area.minY - gap - size.height
        } else if area.maxY + gap + size.height <= screen.maxY {
            area.maxY + gap
        } else {
            max(area.minY, screen.minY) + 28
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    /// Under or over another panel, on the side that is away from the area when both have room.
    static func frame(of size: CGSize, nextTo panel: CGRect, avoiding area: CGRect, in screen: CGRect) -> CGRect {
        let gap = Space.s
        let x = min(max(panel.midX - size.width / 2, screen.minX + gap), screen.maxX - size.width - gap)
        let places = [panel.minY - gap - size.height, panel.maxY + gap].map { CGRect(origin: CGPoint(x: x, y: $0), size: size) }
            .filter { $0.minY >= screen.minY && $0.maxY <= screen.maxY }
        return places.first { !$0.intersects(area) } ?? places.first ?? CGRect(origin: CGPoint(x: x, y: panel.maxY + gap), size: size)
    }
}

extension FrozenDisplay {
    /// Where a rectangle of the frozen picture is on screen, in AppKit's global coordinates.
    func screenRect(_ rect: PixelRect) -> CGRect {
        CGRect(
            x: frame.minX + CGFloat(rect.x) / scale, y: frame.maxY - CGFloat(rect.maxY) / scale,
            width: CGFloat(rect.width) / scale, height: CGFloat(rect.height) / scale
        )
    }

    /// The part of the display that the menu bar and the Dock leave free.
    var visibleFrame: CGRect { NSScreen.screens.first { $0.displayID == id }?.visibleFrame ?? frame }
}
