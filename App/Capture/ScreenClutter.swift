import AppKit

/// What gets in the way of a picture. It is left out of it, and nothing changes on the desktop or in Focus.
nonisolated struct ScreenClutter: OptionSet {
    let rawValue: Int
    static let desktopItems = ScreenClutter(rawValue: 1)
    static let notifications = ScreenClutter(rawValue: 2)

    static let notificationCenter = "com.apple.notificationcenterui"

    /// The windows that show it right now.
    @MainActor var windowIDs: [CGWindowID] {
        guard !isEmpty else { return [] }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { info in
            guard let layer = info[kCGWindowLayer] as? Int, let id = info[kCGWindowNumber] as? CGWindowID,
                  let owner = info[kCGWindowOwnerPID] as? pid_t else { return nil }
            return includes(layer: layer, of: NSRunningApplication(processIdentifier: owner)?.bundleIdentifier) ? id : nil
        }
    }

    /// Icons belong to the Finder. Widgets come from the same app as notifications, but lie behind every window.
    func includes(layer: Int, of app: String?) -> Bool {
        if contains(.desktopItems), layer < 0, app == "com.apple.finder" || app == Self.notificationCenter { return true }
        return contains(.notifications) && layer > 0 && app == Self.notificationCenter
    }
}
