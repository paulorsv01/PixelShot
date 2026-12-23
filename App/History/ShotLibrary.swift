import AppKit
import Observation
import PixelKit
import UniformTypeIdentifiers

/// How words are found on a picture. Tests answer by themselves, because macOS takes a minute to prepare its reader for
/// every new build.
typealias ReadText = @Sendable (CGImage) async throws -> PictureText

/// The captures the app knows about. Every change goes through here, first in memory and then to disk.
@Observable
final class ShotLibrary {
    private(set) var records: [ShotRecord] = []
    /// Changes whenever a thumbnail on disk changes, so views know when to read it again.
    private(set) var revisions: [UUID: Int] = [:]
    /// What is written on the captures that were read already.
    private(set) var texts: [UUID: String] = [:]
    /// The history opens many times a day with the same pictures in it. Gives them back when macOS needs the memory.
    @ObservationIgnored private let thumbnails = NSCache<NSString, CGImage>()
    /// Pictures that are being written, whose text would be the one from before.
    @ObservationIgnored private var saving: Set<UUID> = []
    @ObservationIgnored private var unreadable: Set<UUID> = []
    @ObservationIgnored private var isReading = false
    let store: ShotStore
    @ObservationIgnored private let read: ReadText

    init(store: ShotStore, read: @escaping ReadText = { try await TextReader().read($0) }) {
        self.store = store
        self.read = read
        thumbnails.totalCostLimit = 64 << 20
    }

    func load() async { records = await Self.read(store) }

    /// Finds a capture that came from the command line, which writes to the history by itself.
    func find(_ id: UUID) -> ShotRecord? {
        if let known = record(id) { return known }
        guard let record = try? store.record(id) else { return nil }
        records.insert(record, at: records.firstIndex { $0.createdAt < record.createdAt } ?? records.endIndex)
        return record
    }

    func add(_ record: ShotRecord, image: CGImage, png: Data? = nil) async throws {
        try await Self.write(store) { try $0.add(record, image: image, png: png) }
        records.insert(record, at: 0)
    }

    /// Takes the movie from where it was recorded.
    func add(_ record: ShotRecord, movie: URL, firstFrame: CGImage, pointer: PointerTrack? = nil) async throws {
        try await Self.write(store) { try $0.add(record, movie: movie, firstFrame: firstFrame, pointer: pointer) }
        records.insert(record, at: 0)
    }

    /// Copies a picture or a movie into the history. The file itself never changes.
    func add(contentsOf url: URL) async throws -> ShotRecord {
        let name = url.deletingPathExtension().lastPathComponent
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .audiovisualContent) == true {
            let folder = URL.untilNextLaunch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let movie = folder.appending(path: "movie.mp4")
            try await MovieFile.bring(in: url, to: movie)
            let details = try await MovieFile.details(movie)
            let record = ShotRecord(
                createdAt: .now, kind: .recording, name: name, pixelWidth: details.width, pixelHeight: details.height, scale: 1,
                duration: details.duration
            )
            try await add(record, movie: movie, firstFrame: MovieFile.frame(movie))
            return record
        }
        let (image, scale) = try await Self.picture(url)
        return try await add(image, scale: scale, name: name)
    }

    /// Something that wasn't captured, such as a picture from the clipboard.
    func add(_ image: CGImage, scale: CGFloat, name: String? = nil) async throws -> ShotRecord {
        let record = ShotRecord(
            createdAt: .now, kind: .imported, name: name, pixelWidth: image.width, pixelHeight: image.height, scale: scale
        )
        try await add(record, image: image)
        return record
    }

    /// Makes one picture of several, with everything that was drawn on them, and leaves them as they are.
    func join(_ ids: [UUID], isStacked: Bool) async throws -> ShotRecord {
        let records = ids.compactMap(record).filter { !$0.isRecording }
        let scale = records.map(\.scale).max() ?? 1
        let image = try await Self.write(store) { store in
            let images = try records.map { try store.render($0) }
            guard let image = JoinedPicture(images, isStacked: isStacked, spacing: Int(16 * scale)).render() else { throw ImageFileError.encodingFailed }
            return image
        }
        return try await add(image, scale: scale)
    }

    @concurrent private static func picture(_ url: URL) async throws -> (CGImage, scale: CGFloat) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let image = ImageFile.decode(data) else { throw ImageFileError.unreadable(url) }
        return (image, ImageFile.scale(of: data))
    }

    @discardableResult
    func saveEdits(_ record: ShotRecord, wallpaper: CGImage?) async throws -> ShotRecord {
        let covers = !record.document.redactions.isEmpty
        if covers { texts[record.id] = nil }
        saving.insert(record.id)
        defer { saving.remove(record.id) }
        let saved = try await Self.write(store) { try $0.saveEdits(record, wallpaper: wallpaper) }
        replace(saved)
        revisions[saved.id, default: 0] += 1
        return saved
    }

    func saveMovieEdit(_ record: ShotRecord, _ kept: MovieSession.Kept) async throws {
        try await Self.write(store) {
            try $0.saveMovieEdit(record, movie: kept.movie, redacted: kept.redacted, firstFrame: kept.firstFrame, wallpaper: kept.wallpaper)
        }
        replace(record)
        revisions[record.id, default: 0] += 1
    }

    func toggleFavorite(_ id: UUID) async throws { try await updateDetails(id) { $0.isFavorite.toggle() } }

    func rename(_ id: UUID, to name: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try await updateDetails(id) { $0.name = name.isEmpty ? nil : name }
    }

    func delete(_ id: UUID) async throws {
        try await Self.write(store) { try $0.delete(id) }
        records.removeAll { $0.id == id }
        texts[id] = nil
    }

    func prune(_ policy: RetentionPolicy) async {
        let removed = (try? await Self.write(store) { $0.prune(policy) }) ?? []
        records.removeAll { removed.contains($0.id) }
        removed.forEach { texts[$0] = nil }
    }

    // MARK: - Text

    /// Reads what is written on the captures, the newest first and one at a time, so that nobody notices.
    func readTexts() async {
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        while !Task.isCancelled, let record = records.first(where: needsReading) {
            let revision = revisions[record.id]
            guard let text = try? await Self.readText(of: record.id, in: store, read) else {
                unreadable.insert(record.id)
                continue
            }
            // What was covered meanwhile must not come back. Nothing else runs between this and the end of the turn.
            guard self.record(record.id) != nil, !saving.contains(record.id), revisions[record.id] == revision else { continue }
            if !store.hasText(of: record.id) { try? store.saveText(text, of: record.id) }
            texts[record.id] = text.string
        }
    }

    /// Forgets everything that was read.
    func removeTexts() {
        texts = [:]
        records.forEach { try? store.removeText(of: $0.id) }
    }

    func text(of id: UUID) async throws -> PictureText { try await Self.readText(of: id, in: store, read) }

    func matches(_ record: ShotRecord, _ query: String) -> Bool { record.matches(query, text: texts[record.id]) }

    private func needsReading(_ record: ShotRecord) -> Bool {
        !record.isRecording && texts[record.id] == nil && !unreadable.contains(record.id) && !saving.contains(record.id)
    }

    @concurrent private static func readText(of id: UUID, in store: ShotStore, _ read: ReadText) async throws -> PictureText {
        if let text = store.text(of: id) { return text }
        return try await read(store.image(id))
    }

    /// What a picture is most likely an update of: the one before it of the same window, or at least of the same size.
    func counterpart(of record: ShotRecord) -> ShotRecord? {
        let others = records.filter { $0.id != record.id && !$0.isRecording }
        let older = others.filter { $0.createdAt <= record.createdAt }
        func isSameSize(_ other: ShotRecord) -> Bool { other.pixelWidth == record.pixelWidth && other.pixelHeight == record.pixelHeight }
        return older.first { isSameSize($0) && $0.appName == record.appName && $0.windowTitle == record.windowTitle }
            ?? older.first(where: isSameSize) ?? others.first(where: isSameSize) ?? older.first ?? others.first
    }

    func record(_ id: UUID) -> ShotRecord? { records.first { $0.id == id } }

    func thumbnail(_ id: UUID) async -> CGImage? {
        let key = "\(id) \(revisions[id] ?? 0)" as NSString
        if let known = thumbnails.object(forKey: key) { return known }
        let image = try? await Self.write(store) { try ImageFile.read($0.thumbnailURL(id)) }
        if let image { thumbnails.setObject(image, forKey: key, cost: image.bytesPerRow * image.height) }
        return image
    }

    func png(_ record: ShotRecord) async throws -> Data { try await Self.write(store) { try $0.png(record) } }

    func rendered(_ record: ShotRecord) async throws -> CGImage {
        try await Self.write(store) { try $0.render(record) }
    }

    private func updateDetails(_ id: UUID, change: (inout ShotRecord) -> Void) async throws {
        guard var record = record(id) else { return }
        change(&record)
        replace(record)
        try await Self.write(store) { [record] in try $0.updateDetails(record) }
    }

    private func replace(_ record: ShotRecord) {
        guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
        records[index] = record
    }

    @concurrent private static func read(_ store: ShotStore) async -> [ShotRecord] { store.records() }

    @concurrent private static func write<T: Sendable>(
        _ store: ShotStore, _ work: @Sendable (ShotStore) throws -> T
    ) async throws -> T {
        try work(store)
    }
}
