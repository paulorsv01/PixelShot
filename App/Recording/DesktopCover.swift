import AppKit
import PixelKit
import SwiftUI

/// The wallpaper over the icons and widgets of the desktop while it is being recorded. Leaving out the windows of the
/// Finder would also leave out a folder that opens in the middle of the recording.
final class DesktopCover {
    private let panel: FloatingPanel

    init(_ wallpaper: CGImage, over screen: CGRect) {
        panel = FloatingPanel(
            frame: screen, content: Image(decorative: wallpaper, scale: 1).resizable().aspectRatio(contentMode: .fill)
                .frame(width: screen.width, height: screen.height).clipped()
        )
        // Behind every window, also the ones of the desktop that Stage Manager moves aside.
        panel.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 10)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.orderFrontRegardless()
    }

    var windowID: CGWindowID { CGWindowID(panel.windowNumber) }

    func close() { panel.orderOut(nil) }
}
