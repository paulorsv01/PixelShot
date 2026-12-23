import AppKit

/// Where a window of any app is now.
struct LiveWindow {
    /// In AppKit's global coordinates.
    let frame: CGRect
    /// Whether another app is over it.
    let isCovered: Bool

    /// Nil when it isn't on the screen.
    static func find(_ id: CGWindowID) -> LiveWindow? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        guard let index = list.firstIndex(where: { $0[kCGWindowNumber] as? CGWindowID == id }), let frame = frame(list[index]) else { return nil }
        let owner = list[index][kCGWindowOwnerPID] as? pid_t
        let isCovered = list[..<index].contains { other in
            // What floats over every app, such as the controls of the recording, covers nothing for long.
            other[kCGWindowLayer] as? Int == 0 && other[kCGWindowOwnerPID] as? pid_t != owner && Self.frame(other)?.intersects(frame) == true
        }
        return LiveWindow(frame: frame, isCovered: isCovered)
    }

    /// Also of one that is hidden.
    static func frame(of id: CGWindowID) -> CGRect? {
        (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[CFString: Any]])?.first.flatMap(frame)
    }

    private static func frame(_ window: [CFString: Any]) -> CGRect? {
        guard let bounds = window[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
              let main = NSScreen.screens.first else { return nil }
        return CGRect(x: frame.minX, y: main.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
    }
}
