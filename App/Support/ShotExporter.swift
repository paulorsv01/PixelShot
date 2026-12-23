import AppKit
import PixelKit

/// Gets finished images and movies out of the app: clipboard, folder and drag and drop.
final class ShotExporter {
    private let preferences: Preferences
    private let pasteboard: NSPasteboard

    init(preferences: Preferences, pasteboard: NSPasteboard = .general) {
        self.preferences = preferences
        self.pasteboard = pasteboard
    }

    /// Always as a PNG, because that is what every app takes from the clipboard.
    func copy(_ picture: FinishedPicture, scale: CGFloat) async throws {
        let data = try await Self.file(picture, scale: scale, PictureOptions(isReduced: preferences.picture.isReduced))
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
    }

    func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Copies the file itself, which is how apps take a video or a GIF from the clipboard.
    func copy(_ file: URL, of record: ShotRecord) throws {
        let url = try dragFile(file, of: record)
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
    }

    @discardableResult
    func save(_ picture: FinishedPicture, of record: ShotRecord) async throws -> URL {
        let options = preferences.picture
        let data = try await Self.file(picture, scale: record.scale, options)
        let url = try exportURL(record, extension: options.format.fileExtension)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Where somebody chose, in the format of that file.
    func save(_ picture: FinishedPicture, of record: ShotRecord, to url: URL) async throws {
        var options = preferences.picture
        options.format = PictureFormat(pathExtension: url.pathExtension) ?? options.format
        try await Self.file(picture, scale: record.scale, options).write(to: url, options: .atomic)
    }

    /// Away from the main actor, because a large picture takes up to half a second.
    @concurrent private static func file(_ picture: FinishedPicture, scale: CGFloat, _ options: PictureOptions) async throws -> Data {
        try picture.file(scale: scale, options)
    }

    @discardableResult
    func save(_ file: URL, of record: ShotRecord) throws -> URL {
        let url = try exportURL(record, extension: file.pathExtension)
        try FileManager.default.copyItem(at: file, to: url)
        return url
    }

    func save(_ file: URL, to url: URL) throws {
        // The panel asked about replacing it already.
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: file, to: url)
    }

    private func exportURL(_ record: ShotRecord, extension fileExtension: String) throws -> URL {
        let folder = preferences.exportFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard FileManager.default.isWritableFile(atPath: folder.path(percentEncoded: false)) else {
            throw ExportError.folderUnavailable(folder)
        }
        return Self.availableURL(for: fileName(record), extension: fileExtension, in: folder)
    }

    /// Writes a real file, because many apps only accept dropped files and not promises.
    func dragFile(_ picture: FinishedPicture, of record: ShotRecord) throws -> URL {
        let data = try picture.file(scale: record.scale, preferences.picture)
        let folder = dragFolder(record.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: fileName(record) + "." + preferences.picture.format.fileExtension)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// On the disk of the history, a copy takes no time and no space.
    func dragFile(_ file: URL, of record: ShotRecord) throws -> URL {
        let folder = dragFolder(record.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: fileName(record) + "." + file.pathExtension)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { try FileManager.default.removeItem(at: url) }
        try FileManager.default.copyItem(at: file, to: url)
        return url
    }

    /// Dragged copies predate any redaction, so they go away together with the original pixels.
    func removeDragFiles(of id: UUID) { try? FileManager.default.removeItem(at: dragFolder(id)) }

    /// Dropped files live only for the session. Anything older belongs to a previous launch.
    func removeDragFiles() { try? FileManager.default.removeItem(at: .untilNextLaunch) }

    private func dragFolder(_ id: UUID) -> URL { URL.untilNextLaunch.appending(path: id.uuidString, directoryHint: .isDirectory) }

    func fileName(_ record: ShotRecord) -> String { preferences.fileName.name(of: record) }

    static func availableURL(for name: String, extension fileExtension: String, in folder: URL) -> URL {
        let candidates = sequence(first: 1) { $0 + 1 }.lazy.map { number in
            folder.appending(path: (number == 1 ? name : "\(name) \(number)") + "." + fileExtension)
        }
        return candidates.first { !FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }!
    }
}

extension URL {
    /// Files for other apps to pick up and recordings that are not in the history yet. Not in the container, which macOS
    /// keeps other apps out of.
    static let untilNextLaunch = Bundle.main.bundleIdentifier.map(AppFolder.url)?
        .appending(path: "Until Next Launch", directoryHint: .isDirectory) ?? temporaryDirectory.appending(path: "PixelShot")
}

enum ExportError: LocalizedError {
    case folderUnavailable(URL)

    var errorDescription: String? {
        switch self {
        case let .folderUnavailable(folder):
            String(localized: "PixelShot can't save in “\(folder.lastPathComponent)”. Choose the folder again in Settings, Saving.")
        }
    }
}
