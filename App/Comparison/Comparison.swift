import CoreGraphics
import Observation
import PixelKit

/// Two captures of the same thing and what changed between them.
@Observable
final class Comparison {
    enum Layout: CaseIterable {
        case slider, sideBySide
    }

    enum Side {
        case before, after
    }

    struct Picture {
        let record: ShotRecord
        let image: CGImage
    }

    private(set) var before: Picture
    private(set) var after: Picture
    var layout = Layout.slider
    var marksChanges = true
    /// Where the line between the two is, from 0 to 1. Everything on its left is from before.
    private(set) var position: CGFloat = 0.5
    /// What changed. Nil while it is being found out.
    private(set) var changes: [PixelRect]?

    @ObservationIgnored private let load: (ShotRecord) throws -> CGImage
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Nobody sees less than this, and compression and smooth edges cause it all the time.
    nonisolated private static let tolerance = 6

    init(before: ShotRecord, after: ShotRecord, load: @escaping (ShotRecord) throws -> CGImage) throws {
        self.load = load
        self.before = try Picture(record: before, image: load(before))
        self.after = try Picture(record: after, image: load(after))
        findChanges()
    }

    /// Large enough for both, which share their top-left corner.
    var canvas: CGSize {
        CGSize(width: max(before.image.width, after.image.width), height: max(before.image.height, after.image.height))
    }

    var scale: CGFloat { after.record.scale }
    var haveSameSize: Bool { before.image.width == after.image.width && before.image.height == after.image.height }

    func picture(_ side: Side) -> Picture { side == .before ? before : after }

    func choose(_ record: ShotRecord, as side: Side) throws {
        let chosen = try Picture(record: record, image: load(record))
        if side == .before { before = chosen } else { after = chosen }
        findChanges()
    }

    func swap() { (before, after) = (after, before) }

    func moveLine(to position: CGFloat) { self.position = min(max(position, 0), 1) }

    func sideBySide(titles: (before: String, after: String)) -> CGImage? {
        ComparisonPicture(
            before: before.image, after: after.image, regions: marksChanges ? changes ?? [] : [], scale: scale
        ).render(titles: titles)
    }

    func finished() async { await work?.value }

    private func findChanges() {
        work?.cancel()
        changes = nil
        work = Task { [weak self, before = before.image, after = after.image] in
            let found = await Self.changes(from: before, to: after)
            if !Task.isCancelled { self?.changes = found }
        }
    }

    @concurrent private static func changes(from before: CGImage, to after: CGImage) async -> [PixelRect] {
        ImageComparison.regions(from: before, to: after, tolerance: tolerance) ?? []
    }
}
