import AppKit
import ArgumentParser
import PixelKit

struct WindowCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "window",
        abstract: "See which windows can be captured.",
        subcommands: [List.self]
    )

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List windows from front to back.",
            discussion: "Titles only appear when the terminal is allowed to record the screen.\n\nExample:\n  pixelshot window list --json"
        )
        @OptionGroup var format: OutputOptions

        private struct Window: Encodable {
            let number: Int
            let app: String
            let bundleIdentifier: String?
            let title: String?
            let width: Int
            let height: Int
        }

        func run() throws {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            let windows = (list as? [[CFString: Any]] ?? []).compactMap { info -> Window? in
                guard info[kCGWindowLayer] as? Int == 0, let number = info[kCGWindowNumber] as? Int,
                      let app = info[kCGWindowOwnerName] as? String, let bounds = info[kCGWindowBounds] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 40, frame.height > 40 else { return nil }
                let process = (info[kCGWindowOwnerPID] as? pid_t).flatMap(NSRunningApplication.init(processIdentifier:))
                return Window(
                    number: number, app: app, bundleIdentifier: process?.bundleIdentifier,
                    title: info[kCGWindowName] as? String, width: Int(frame.width), height: Int(frame.height)
                )
            }
            if format.json { return try Console.json(windows) }
            for window in windows {
                let identifier = window.bundleIdentifier ?? "-"
                print(["\(window.number)", identifier, "\(window.width)x\(window.height)", window.title ?? window.app].joined(separator: "\t"))
            }
        }
    }
}
