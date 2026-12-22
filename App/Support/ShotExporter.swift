import AppKit
import PixelKit

/// Gets finished images out of the app: clipboard, folder and drag and drop.
final class ShotExporter {
    private let preferences: Preferences
    private let pasteboard: NSPasteboard
    private let dragFolder: URL

    init(preferences: Preferences, pasteboard: NSPasteboard = .general) {
        self.preferences = preferences
        self.pasteboard = pasteboard
        dragFolder = URL.temporaryDirectory.appending(path: "PixelShot", directoryHint: .isDirectory)
    }

    func copy(_ image: CGImage, scale: CGFloat) throws {
        let data = try ImageFile.png(image, scale: scale)
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
    }

    @discardableResult
    func save(_ image: CGImage, of record: ShotRecord) throws -> URL {
        let data = try ImageFile.png(image, scale: record.scale)
        let folder = preferences.exportFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = Self.availableURL(for: Self.fileName(record), in: folder)
        try data.write(to: url, options: .withoutOverwriting)
        return url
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

    /// Dragged copies predate any redaction, so they go away together with the original pixels.
    func removeDragFiles(of id: UUID) { try? FileManager.default.removeItem(at: dragFolder(id)) }

    /// Dropped files live only for the session. Anything older belongs to a previous launch.
    func removeDragFiles() { try? FileManager.default.removeItem(at: dragFolder) }

    private func dragFolder(_ id: UUID) -> URL { dragFolder.appending(path: id.uuidString, directoryHint: .isDirectory) }

    static func fileName(_ record: ShotRecord) -> String {
        if let name = record.name { return name.replacing(/[\/:]/, with: "-") }
        let style = Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: Calendar(identifier: .gregorian)
        )
        return "PixelShot \(record.createdAt.formatted(style))"
    }

    static func availableURL(for name: String, in folder: URL) -> URL {
        let candidates = sequence(first: 1) { $0 + 1 }.lazy.map { number in
            folder.appending(path: number == 1 ? "\(name).png" : "\(name) \(number).png")
        }
        return candidates.first { !FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }!
    }
}
