import Foundation

/// What the command line asks the running app to do.
public enum HostRequest: Codable, Hashable, Sendable {
    /// Needs the person's permission, unless they gave it to that app for good.
    case capture(CaptureTarget)
    /// Opens a picture of the history in the editor with these annotations on it. `waits` answers only once the
    /// person is done with it.
    case show(UUID, annotations: [Annotation], waits: Bool)
    /// Opens a picture of the history next to an earlier one.
    case compare(UUID, before: UUID)

    /// Next to the history, inside a folder only the user can open.
    public static func socketURL(bundleIdentifier: String) -> URL {
        AppFolder.url(bundleIdentifier: bundleIdentifier).appending(path: "cli.sock")
    }
}

public enum CaptureTarget: Codable, Hashable, Sendable {
    /// The user picks on the frozen screen.
    case interactive
    case area(PixelRect, display: UInt32?)
    case display(UInt32?)
    /// The frontmost window of an app, or one window by its number.
    case window(bundleIdentifier: String?, number: UInt32?)
}

public enum HostResponse: Codable, Hashable, Sendable {
    /// The capture is in the history under this identifier.
    case captured(UUID)
    /// The picture is in the editor, or the person finished with it. The document is what they see, which may not
    /// be saved yet, and the problems are for whoever placed the annotations.
    case shown(ShotDocument, problems: [String])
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
