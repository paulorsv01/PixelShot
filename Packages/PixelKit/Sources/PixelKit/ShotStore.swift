import CoreGraphics
import Foundation

public struct ShotRecord: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Hashable, Sendable {
        case area, window, display, scroll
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
    public var document: ShotDocument

    public init(
        id: UUID = UUID(), createdAt: Date, kind: Kind, appName: String? = nil,
        bundleIdentifier: String? = nil, windowTitle: String? = nil, name: String? = nil,
        isFavorite: Bool = false, pixelWidth: Int, pixelHeight: Int, scale: CGFloat,
        document: ShotDocument = ShotDocument()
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
        self.document = document
    }

    public var title: String {
        [name, windowTitle, appName].compactMap(\.self).first { !$0.isEmpty } ?? "Screenshot"
    }

    public func matches(_ query: String) -> Bool {
        let words = query.split(separator: " ")
        let text = [name, windowTitle, appName].compactMap(\.self).joined(separator: " ")
        return words.allSatisfy { text.localizedStandardContains($0) }
    }

    /// Window captures keep the transparent corners the system gave them.
    public var renderer: ShotRenderer { ShotRenderer(scale: scale, roundsCorners: kind != .window) }
}

public struct RetentionPolicy: Hashable, Sendable {
    public var maxAge: TimeInterval?
    public var maxBytes: Int?

    public init(maxAge: TimeInterval?, maxBytes: Int?) {
        self.maxAge = maxAge
        self.maxBytes = maxBytes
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
        static let record = "shot.json"
        static let thumbnail = "thumbnail.png"
        static let wallpaper = "wallpaper.png"
    }

    public func originalURL(_ id: UUID) -> URL { folder(id).appending(path: File.original) }
    public func thumbnailURL(_ id: UUID) -> URL { folder(id).appending(path: File.thumbnail) }

    public func add(_ record: ShotRecord, image: CGImage) throws {
        let folder = folder(record.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try ImageFile.png(image, scale: record.scale).write(to: originalURL(record.id), options: .atomic)
            try writeThumbnail(record, image: image, wallpaper: nil)
            // The record goes last: a folder without one is an unfinished capture and is ignored.
            try writeRecord(record)
        } catch {
            try? FileManager.default.removeItem(at: folder)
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
            try ImageFile.png(burned, scale: record.scale).write(to: originalURL(record.id), options: .atomic)
            image = burned
            record.document.layers.removeAll {
                if case .redaction = $0.content { true } else { false }
            }
        }
        if record.document.backdrop.usesWallpaper {
            if let wallpaper {
                try ImageFile.png(wallpaper, scale: record.scale).write(to: wallpaperURL(record.id), options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: wallpaperURL(record.id))
        }
        try writeThumbnail(record, image: image, wallpaper: wallpaper ?? self.wallpaper(record.id))
        try writeRecord(record)
        return record
    }

    public func delete(_ id: UUID) throws { try FileManager.default.removeItem(at: folder(id)) }

    /// Removes captures that are too old, then the oldest ones until the rest fits. Favourites stay.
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
        guard let maxBytes = policy.maxBytes else { return removed }
        var total = kept.reduce(0) { $0 + byteCount($1.id) }
        for record in kept.reversed() where total > maxBytes && !record.isFavorite {
            let size = byteCount(record.id)
            guard (try? delete(record.id)) != nil else { continue }
            total -= size
            removed.append(record.id)
        }
        return removed
    }

    public func totalBytes() -> Int {
        folders().reduce(0) { total, url in
            UUID(uuidString: url.lastPathComponent).map { total + byteCount($0) } ?? total
        }
    }

    // MARK: - Files

    private func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString, directoryHint: .isDirectory) }

    private func wallpaperURL(_ id: UUID) -> URL { folder(id).appending(path: File.wallpaper) }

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
