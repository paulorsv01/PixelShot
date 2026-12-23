import CoreGraphics
import Foundation

public struct ShotRecord: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Hashable, Sendable {
        case area, window, display, scroll, recording
        /// A file that somebody opened.
        case imported
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, kind, appName, bundleIdentifier, windowTitle, name, isFavorite, pixelWidth, pixelHeight, scale, duration, document
        /// The name from when trimming was all there was.
        case edit = "trim"
    }

    public let id: UUID
    public let createdAt: Date
    public let kind: Kind
    public var appName: String?
    public var bundleIdentifier: String?
    public var windowTitle: String?
    /// A name typed by the user. `title` falls back to the window and app names.
    public var name: String?
    public var isFavorite: Bool
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let scale: CGFloat
    /// The length in seconds of a recording.
    public let duration: TimeInterval?
    /// What was made of a recording. Nil leaves it as it was recorded.
    public var edit: MovieEdit?
    public var document: ShotDocument

    public init(
        id: UUID = UUID(), createdAt: Date, kind: Kind, appName: String? = nil,
        bundleIdentifier: String? = nil, windowTitle: String? = nil, name: String? = nil,
        isFavorite: Bool = false, pixelWidth: Int, pixelHeight: Int, scale: CGFloat,
        duration: TimeInterval? = nil, edit: MovieEdit? = nil, document: ShotDocument = ShotDocument()
    ) {
        self.id = id
        self.createdAt = createdAt
        self.kind = kind
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.windowTitle = windowTitle
        self.name = name
        self.isFavorite = isFavorite
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scale = scale
        self.duration = duration
        self.edit = edit
        self.document = document
    }

    public var isRecording: Bool { kind == .recording }

    /// How long the finished recording plays.
    public var playedDuration: TimeInterval? { edit?.length ?? duration }

    public var title: String {
        [name, windowTitle, appName].compactMap(\.self).first { !$0.isEmpty } ?? (isRecording ? "Recording" : "Screenshot")
    }

    /// `text` is what is written on the picture. Every word has to be there or in the names, in any order.
    public func matches(_ query: String, text: String? = nil) -> Bool {
        let names = [name, windowTitle, appName].compactMap(\.self).joined(separator: " ")
        return query.split(separator: " ").allSatisfy { word in
            names.localizedStandardContains(word) || text?.localizedStandardContains(word) == true
        }
    }

    /// Window captures keep the transparent corners the system gave them.
    public var renderer: ShotRenderer { ShotRenderer(scale: scale, roundsCorners: kind != .window) }
}

public struct RetentionPolicy: Hashable, Sendable {
    public var maxAge: TimeInterval?
    public var maxBytes: Int?
    /// Recordings have their own limit, so that a long one never pushes screenshots out.
    public var maxRecordingBytes: Int?

    public init(maxAge: TimeInterval?, maxBytes: Int?, maxRecordingBytes: Int? = nil) {
        self.maxAge = maxAge
        self.maxBytes = maxBytes
        self.maxRecordingBytes = maxRecordingBytes
    }
}

/// The capture history on disk: one folder per capture with its original, record and thumbnail.
public struct ShotStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    private enum File {
        static let original = "original.png"
        static let movie = "original.mp4"
        static let editedMovie = "trimmed.mp4"
        static let record = "shot.json"
        static let thumbnail = "thumbnail.png"
        static let wallpaper = "wallpaper.png"
        static let text = "text.json"
        static let pointer = "pointer.json"
    }

    public func originalURL(_ id: UUID) -> URL { folder(id).appending(path: File.original) }
    public func thumbnailURL(_ id: UUID) -> URL { folder(id).appending(path: File.thumbnail) }

    /// `png` is the same image when somebody encoded it already, which takes longer than all the rest.
    public func add(_ record: ShotRecord, image: CGImage, png: Data? = nil) throws {
        try create(record) {
            try (png ?? ImageFile.png(image, scale: record.scale)).write(to: originalURL(record.id), options: .atomic)
            try writeThumbnail(record, image: image, wallpaper: nil)
        }
    }

    /// Takes the movie from where it was recorded instead of copying it, since it can be bigger than the free memory.
    public func add(_ record: ShotRecord, movie: URL, firstFrame: CGImage, pointer: PointerTrack? = nil) throws {
        try create(record) {
            if let pointer, !pointer.isEmpty { try JSONEncoder().encode(pointer).write(to: pointerURL(record.id), options: .atomic) }
            try ImageFile.thumbnail(firstFrame).write(to: thumbnailURL(record.id), options: .atomic)
        }
        // Moving comes last, so that whatever fails leaves the movie where it was.
        do {
            try FileManager.default.moveItem(at: movie, to: originalMovieURL(record.id))
        } catch {
            try? delete(record.id)
            throw error
        }
    }

    public func image(_ id: UUID) throws -> CGImage { try ImageFile.read(originalURL(id)) }

    /// The wallpaper this capture was framed with, so it looks the same after the desktop changes.
    public func wallpaper(_ id: UUID) -> CGImage? { try? ImageFile.read(wallpaperURL(id)) }

    /// The finished image, exactly as it is copied, saved or dragged out.
    public func render(_ record: ShotRecord) throws -> CGImage {
        let image = try image(record.id)
        let wallpaper = record.document.backdrop.usesWallpaper ? wallpaper(record.id) : nil
        guard let output = record.renderer.render(image, document: record.document, wallpaper: wallpaper) else {
            throw ImageFileError.encodingFailed
        }
        return output
    }

    /// The finished image as a file. What is stored already is that file while nothing was changed.
    public func png(_ record: ShotRecord) throws -> Data {
        guard record.document.changesPicture else { return try Data(contentsOf: originalURL(record.id)) }
        return try ImageFile.png(render(record), scale: record.scale)
    }

    /// Where the pointer went during a recording. Nil when it isn't known.
    public func pointer(of id: UUID) -> PointerTrack? {
        (try? Data(contentsOf: pointerURL(id))).flatMap { try? JSONDecoder().decode(PointerTrack.self, from: $0) }
    }

    /// Everything that was recorded, whatever was made of it later.
    public func originalMovieURL(_ id: UUID) -> URL { folder(id).appending(path: File.movie) }

    /// The finished movie, exactly as it is copied, saved or dragged out.
    public func movieURL(_ record: ShotRecord) -> URL {
        record.edit == nil ? originalMovieURL(record.id) : editedMovieURL(record.id)
    }

    /// Keeps the edited movie next to the original, which stays as it was recorded.
    /// Without an edit in the record, the original becomes the finished movie again.
    ///
    /// `redacted` takes the place of the original when something in it was covered, so that what is under it is gone from the history too.
    public func saveMovieEdit(
        _ record: ShotRecord, movie: URL?, redacted: URL? = nil, firstFrame: CGImage, wallpaper: CGImage? = nil
    ) throws {
        if let redacted { _ = try FileManager.default.replaceItemAt(originalMovieURL(record.id), withItemAt: redacted) }
        let edited = editedMovieURL(record.id)
        try? FileManager.default.removeItem(at: edited)
        if let movie { try FileManager.default.moveItem(at: movie, to: edited) }
        try writeWallpaper(wallpaper, of: record, isUsed: record.edit?.look.backdrop.usesWallpaper == true)
        try ImageFile.thumbnail(firstFrame).write(to: thumbnailURL(record.id), options: .atomic)
        try writeRecord(record)
    }

    public func record(_ id: UUID) throws -> ShotRecord {
        let data = try Data(contentsOf: folder(id).appending(path: File.record))
        return try Self.decoder.decode(ShotRecord.self, from: data)
    }

    /// Newest first. Folders that can't be read are skipped so one bad capture never hides the rest.
    public func records() -> [ShotRecord] {
        folders().compactMap { UUID(uuidString: $0.lastPathComponent) }
            .compactMap { try? record($0) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Updates name, favourite and similar details without touching the pixels.
    public func updateDetails(_ record: ShotRecord) throws { try writeRecord(record) }

    /// Saves the user's edits. Redactions are burned into the stored original, so what they cover is
    /// gone from the history too, and the returned record no longer lists them as layers.
    @discardableResult
    public func saveEdits(_ record: ShotRecord, wallpaper: CGImage? = nil) throws -> ShotRecord {
        var record = record
        var image = try image(record.id)
        if !record.document.redactions.isEmpty {
            guard let burned = record.renderer.burningRedactions(of: record.document, into: image) else {
                throw ImageFileError.encodingFailed
            }
            // It still has the words that are about to be covered.
            try removeText(of: record.id)
            try ImageFile.png(burned, scale: record.scale).write(to: originalURL(record.id), options: .atomic)
            image = burned
            record.document.layers.removeAll { $0.isRedaction || $0.isPicture }
        }
        try writeWallpaper(wallpaper, of: record, isUsed: record.document.backdrop.usesWallpaper)
        try writeThumbnail(record, image: image, wallpaper: wallpaper ?? self.wallpaper(record.id))
        try writeRecord(record)
        return record
    }

    // MARK: - Text

    /// What is written on a capture, for finding it. Nil when nobody has read it yet.
    public func text(of id: UUID) -> PictureText? {
        (try? Data(contentsOf: textURL(id))).flatMap { try? JSONDecoder().decode(PictureText.self, from: $0) }
    }

    public func hasText(of id: UUID) -> Bool { FileManager.default.fileExists(atPath: textURL(id).path(percentEncoded: false)) }

    /// The text has to come from the picture as it is stored now, without what was covered since.
    public func saveText(_ text: PictureText, of id: UUID) throws {
        try JSONEncoder().encode(text).write(to: textURL(id), options: .atomic)
    }

    public func removeText(of id: UUID) throws {
        guard hasText(of: id) else { return }
        try FileManager.default.removeItem(at: textURL(id))
    }

    public func delete(_ id: UUID) throws { try FileManager.default.removeItem(at: folder(id)) }

    /// Removes captures that are too old, then the oldest ones until the rest fits. Favourites stay.
    /// Recordings and screenshots fill separate limits.
    @discardableResult
    public func prune(_ policy: RetentionPolicy, now: Date = .now) -> [UUID] {
        var removed: [UUID] = []
        var kept: [ShotRecord] = []
        for record in records() {
            if !record.isFavorite, let maxAge = policy.maxAge, now.timeIntervalSince(record.createdAt) > maxAge {
                if (try? delete(record.id)) != nil { removed.append(record.id) }
            } else {
                kept.append(record)
            }
        }
        removed += shrink(kept.filter { !$0.isRecording }, to: policy.maxBytes)
        removed += shrink(kept.filter(\.isRecording), to: policy.maxRecordingBytes)
        return removed
    }

    /// Deletes from the end of a list that starts with the newest.
    private func shrink(_ records: [ShotRecord], to maxBytes: Int?) -> [UUID] {
        guard let maxBytes else { return [] }
        var removed: [UUID] = []
        var total = totalBytes(of: records)
        for record in records.reversed() where total > maxBytes && !record.isFavorite {
            let size = byteCount(record.id)
            guard (try? delete(record.id)) != nil else { continue }
            total -= size
            removed.append(record.id)
        }
        return removed
    }

    public func totalBytes(of records: [ShotRecord]) -> Int { records.reduce(0) { $0 + byteCount($1.id) } }

    // MARK: - Files

    private func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString, directoryHint: .isDirectory) }

    private func textURL(_ id: UUID) -> URL { folder(id).appending(path: File.text) }

    private func pointerURL(_ id: UUID) -> URL { folder(id).appending(path: File.pointer) }

    private func wallpaperURL(_ id: UUID) -> URL { folder(id).appending(path: File.wallpaper) }

    private func editedMovieURL(_ id: UUID) -> URL { folder(id).appending(path: File.editedMovie) }

    private func create(_ record: ShotRecord, writeFiles: () throws -> Void) throws {
        let folder = folder(record.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try writeFiles()
            // The record goes last: a folder without one is an unfinished capture and is ignored.
            try writeRecord(record)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private func folders() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
    }

    private func byteCount(_ id: UUID) -> Int {
        let files = try? FileManager.default.contentsOfDirectory(
            at: folder(id), includingPropertiesForKeys: [.totalFileAllocatedSizeKey]
        )
        return (files ?? []).reduce(0) { total, url in
            total + ((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
    }

    private func writeThumbnail(_ record: ShotRecord, image: CGImage, wallpaper: CGImage?) throws {
        let rendered = record.renderer.render(image, document: record.document, wallpaper: wallpaper) ?? image
        try ImageFile.thumbnail(rendered).write(to: thumbnailURL(record.id), options: .atomic)
    }

    /// Without a new one, the one from before stays for as long as it is used.
    private func writeWallpaper(_ wallpaper: CGImage?, of record: ShotRecord, isUsed: Bool) throws {
        if !isUsed {
            try? FileManager.default.removeItem(at: wallpaperURL(record.id))
        } else if let wallpaper {
            try ImageFile.png(wallpaper, scale: record.scale).write(to: wallpaperURL(record.id), options: .atomic)
        }
    }

    private func writeRecord(_ record: ShotRecord) throws {
        let data = try Self.encoder.encode(record)
        try data.write(to: folder(record.id).appending(path: File.record), options: .atomic)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
