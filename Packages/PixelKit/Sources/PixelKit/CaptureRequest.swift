import Foundation

/// What the command line asks the running app to capture.
public struct CaptureRequest: Codable, Hashable, Sendable {
    public enum Target: Codable, Hashable, Sendable {
        /// The user picks on the frozen screen.
        case interactive
        case area(PixelRect, display: UInt32?)
        case display(UInt32?)
        /// The frontmost window of an app, or one window by its number.
        case window(bundleIdentifier: String?, number: UInt32?)
    }

    public var target: Target

    public init(target: Target) {
        self.target = target
    }

    /// Next to the history, inside a folder only the user can open.
    public static func socketURL(bundleIdentifier: String) -> URL {
        AppFolder.url(bundleIdentifier: bundleIdentifier).appending(path: "cli.sock")
    }
}

public enum CaptureResponse: Codable, Hashable, Sendable {
    /// The capture is in the history under this identifier.
    case captured(UUID)
    case cancelled
    case failed(message: String)
}

/// Where the app keeps its files. Debug builds have their own identifier and therefore their own folder.
public enum AppFolder {
    public static func url(bundleIdentifier: String) -> URL {
        URL.applicationSupportDirectory.appending(path: bundleIdentifier, directoryHint: .isDirectory)
    }

    public static func history(bundleIdentifier: String) -> URL {
        url(bundleIdentifier: bundleIdentifier).appending(path: "History", directoryHint: .isDirectory)
    }
}
