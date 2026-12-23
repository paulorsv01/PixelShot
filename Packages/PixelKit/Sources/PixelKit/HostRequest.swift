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

    /// Inside a folder only the user can open. The sandbox of the app allows no socket outside of its container.
    public static func socketURL(bundleIdentifier: String) -> URL {
        AppFolder.home.appending(path: "Library/Containers/\(bundleIdentifier)/Data/cli/app.sock")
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
    /// The one of the user. In a sandbox, the usual ways to ask for it give the container of the app.
    public static let home: URL = getpwuid(getuid()).map {
        URL(filePath: String(cString: $0.pointee.pw_dir), directoryHint: .isDirectory)
    } ?? .homeDirectory

    public static func url(bundleIdentifier: String) -> URL {
        home.appending(path: "Library/Application Support/\(bundleIdentifier)", directoryHint: .isDirectory)
    }

    public static func history(bundleIdentifier: String) -> URL {
        url(bundleIdentifier: bundleIdentifier).appending(path: "History", directoryHint: .isDirectory)
    }
}
