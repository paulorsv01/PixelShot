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

    func copy(_ image: CGImage, scale: CGFloat) throws { try copy(png: ImageFile.png(image, scale: scale)) }

    func copy(png data: Data) {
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
    func save(_ image: CGImage, of record: ShotRecord) throws -> URL {
        try save(png: ImageFile.png(image, scale: record.scale), of: record)
    }

    @discardableResult
    func save(png data: Data, of record: ShotRecord) throws -> URL {
        let url = try exportURL(record, extension: "png")
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    @discardableResult
    func save(_ file: URL, of record: ShotRecord) throws -> URL {
        let url = try exportURL(record, extension: file.pathExtension)
        try FileManager.default.copyItem(at: file, to: url)
        return url
    }

    private func exportURL(_ record: ShotRecord, extension fileExtension: String) throws -> URL {
        let folder = preferences.exportFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return Self.availableURL(for: Self.fileName(record), extension: fileExtension, in: folder)
    }

    /// Writes a real file, because many apps only accept dropped files and not promises.
    func dragFile(_ image: CGImage, of record: ShotRecord) throws -> URL {
        let data = try ImageFile.png(image, scale: record.scale)
        let folder = dragFolder(record.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: Self.fileName(record) + ".png")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// On the disk of the history, a copy takes no time and no space.
    func dragFile(_ file: URL, of record: ShotRecord) throws -> URL {
        let folder = dragFolder(record.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: Self.fileName(record) + "." + file.pathExtension)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { try FileManager.default.removeItem(at: url) }
        try FileManager.default.copyItem(at: file, to: url)
        return url
    }

    /// Dragged copies predate any redaction, so they go away together with the original pixels.
    func removeDragFiles(of id: UUID) { try? FileManager.default.removeItem(at: dragFolder(id)) }

    /// Dropped files live only for the session. Anything older belongs to a previous launch.
    func removeDragFiles() { try? FileManager.default.removeItem(at: .untilNextLaunch) }

    private func dragFolder(_ id: UUID) -> URL { URL.untilNextLaunch.appending(path: id.uuidString, directoryHint: .isDirectory) }

    static func fileName(_ record: ShotRecord) -> String {
        if let name = record.name { return name.replacing(/[\/:]/, with: "-") }
        let style = Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: Calendar(identifier: .gregorian)
        )
        return "PixelShot \(record.createdAt.formatted(style))"
    }

    static func availableURL(for name: String, extension fileExtension: String, in folder: URL) -> URL {
        let candidates = sequence(first: 1) { $0 + 1 }.lazy.map { number in
            folder.appending(path: (number == 1 ? name : "\(name) \(number)") + "." + fileExtension)
        }
        return candidates.first { !FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }!
    }
}

extension URL {
    /// Files for other apps to pick up and recordings that are not in the history yet.
    static let untilNextLaunch = temporaryDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "PixelShot", directoryHint: .isDirectory)
}
