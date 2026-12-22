import AppKit
import Observation
import PixelKit

/// The captures the app knows about. Every change goes through here, first in memory and then to disk.
@Observable
final class ShotLibrary {
    private(set) var records: [ShotRecord] = []
    /// Changes whenever a thumbnail on disk changes, so views know when to read it again.
    private(set) var revisions: [UUID: Int] = [:]
    let store: ShotStore

    init(store: ShotStore) {
        self.store = store
    }

    func load() async { records = await Self.read(store) }

    /// Finds a capture that came from the command line, which writes to the history by itself.
    func find(_ id: UUID) -> ShotRecord? {
        if let known = record(id) { return known }
        guard let record = try? store.record(id) else { return nil }
        records.insert(record, at: records.firstIndex { $0.createdAt < record.createdAt } ?? records.endIndex)
        return record
    }

    func add(_ record: ShotRecord, image: CGImage) async throws {
        try await Self.write(store) { try $0.add(record, image: image) }
        records.insert(record, at: 0)
    }

    /// Takes the movie from where it was recorded.
    func add(_ record: ShotRecord, movie: URL, firstFrame: CGImage) async throws {
        try await Self.write(store) { try $0.add(record, movie: movie, firstFrame: firstFrame) }
        records.insert(record, at: 0)
    }

    @discardableResult
    func saveEdits(_ record: ShotRecord, wallpaper: CGImage?) async throws -> ShotRecord {
        let saved = try await Self.write(store) { try $0.saveEdits(record, wallpaper: wallpaper) }
        replace(saved)
        revisions[saved.id, default: 0] += 1
        return saved
    }

    func saveTrim(_ record: ShotRecord, movie: URL?, firstFrame: CGImage) async throws {
        try await Self.write(store) { try $0.saveTrim(record, movie: movie, firstFrame: firstFrame) }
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
    }

    func prune(_ policy: RetentionPolicy) async {
        let removed = (try? await Self.write(store) { $0.prune(policy) }) ?? []
        records.removeAll { removed.contains($0.id) }
    }

    func record(_ id: UUID) -> ShotRecord? { records.first { $0.id == id } }

    func thumbnail(_ id: UUID) async -> CGImage? {
        try? await Self.write(store) { try ImageFile.read($0.thumbnailURL(id)) }
    }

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
