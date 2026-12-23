import CoreGraphics

/// Joins frames of a scrolling region into one tall image.
///
/// Rows that scrolled are found again in the next frame because their pixels don't change, only their
/// position. When the match is missing or could be in two places the frame is refused, so the result
/// never skips or repeats content without the caller knowing.
public struct ScrollStitcher: Sendable {
    public enum Outcome: Hashable, Sendable {
        /// Nothing new: the same content, or content that was already captured.
        case unchanged
        case appended(rows: Int)
        /// The frame has nothing in common with the last accepted one.
        case lost
        /// The frame fits in more than one position, such as in a list of identical rows.
        case ambiguous
        case full
    }

    fileprivate struct Frame {
        let buffer: PixelBuffer
        let rows: [Int]

        /// What identifies each row that differs from the one above it. Rows inside a plain block are
        /// all alike and would match several positions, so they have none.
        var edges: [Int?] {
            rows.indices.map { $0 > 0 && rows[$0] != rows[$0 - 1] ? [rows[$0 - 1], rows[$0]].hashValue : nil }
        }
    }

    /// A moment to go back to. The rows of then are still the first ones later on, so it doesn't keep them again.
    public struct Checkpoint: Sendable {
        fileprivate let reference: Frame
        fileprivate let position: Int
        fileprivate let covered: Int
    }

    public static let maxHeight = 60_000

    public let width: Int
    private let colorSpace: CGColorSpace?
    /// The frame that reached furthest down, and where its top is in the joined image.
    private var reference: Frame
    private var position = 0
    /// Finished rows. The bottom of `reference` stays out until no later frame can replace it.
    private var bytes: [UInt8] = []
    private var covered = 0

    public init?(_ first: CGImage) {
        guard let frame = Self.frame(first) else { return nil }
        reference = frame
        width = frame.buffer.width
        colorSpace = first.colorSpace
    }

    public var height: Int { position + reference.buffer.height }

    public mutating func add(_ image: CGImage) -> Outcome {
        guard height < Self.maxHeight else { return .full }
        guard let next = Self.frame(image), next.buffer.width == width, next.rows.count == reference.rows.count else {
            return .lost
        }
        let shift: Int
        switch Self.shift(from: reference, to: next) {
        case .none: return .unchanged
        case .missing: return .lost
        case .ambiguous: return .ambiguous
        case let .by(rows): shift = rows
        }
        guard shift > 0 else { return .unchanged }

        let bottom = Self.scrollingBottom(from: reference.rows, to: next.rows, shift: shift)
        if covered == 0 { append(reference, rows: 0 ..< bottom, endingAt: bottom) }
        let start = covered - (position + shift)
        // Starting inside a header that stays in place would paste it in the middle of the page.
        guard start >= Self.stickyTop(reference.rows, next.rows) else { return .lost }
        position += shift
        reference = next
        if start < bottom { append(next, rows: start ..< bottom, endingAt: position + bottom) }
        return .appended(rows: shift)
    }

    public var checkpoint: Checkpoint { Checkpoint(reference: reference, position: position, covered: covered) }

    public mutating func restore(_ checkpoint: Checkpoint) {
        (reference, position, covered) = (checkpoint.reference, checkpoint.position, checkpoint.covered)
        bytes.removeSubrange((covered * width * 4)...)
    }

    public func makeImage() -> CGImage? { image(from: 0) }

    /// A small picture of the last rows, enough to see where the capture is.
    public func tail(rows: Int, maxPixels: Int) -> CGImage? {
        guard let image = image(from: max(0, height - rows)) else { return nil }
        return try? ImageFile.resized(image, maxPixels: maxPixels)
    }

    // MARK: - Private

    private func image(from start: Int) -> CGImage? {
        let stride = width * 4
        let rest = max(start, covered) - position ..< reference.buffer.height
        let rows = bytes[min(start, covered) * stride ..< covered * stride]
            + reference.buffer.bytes[rest.lowerBound * stride ..< rest.upperBound * stride]
        return PixelBuffer(width: width, height: rows.count / stride, bytes: Array(rows)).makeImage(colorSpace: colorSpace)
    }

    private mutating func append(_ frame: Frame, rows: Range<Int>, endingAt end: Int) {
        bytes += frame.buffer.bytes[rows.lowerBound * width * 4 ..< rows.upperBound * width * 4]
        covered = end
    }

    private static func frame(_ image: CGImage) -> Frame? {
        guard let buffer = PixelBuffer(image) else { return nil }
        // Overlay scroll bars sit on the right edge and move on their own.
        let ignored = min(buffer.width / 10, 32)
        let count = (buffer.width - ignored) * 4
        let rows = buffer.bytes.withUnsafeBytes { bytes in
            (0 ..< buffer.height).map { y in
                var hasher = Hasher()
                hasher.combine(bytes: UnsafeRawBufferPointer(rebasing: bytes[y * buffer.width * 4 ..< y * buffer.width * 4 + count]))
                return hasher.finalize()
            }
        }
        return Frame(buffer: buffer, rows: rows)
    }

    private enum Shift {
        case none, missing, ambiguous
        case by(Int)
    }

    /// Every edge that isn't where it was votes for how far it moved. Edges that appear all over the
    /// place, such as the lines of a list, say nothing about the distance and don't vote.
    private static func shift(from old: Frame, to new: Frame) -> Shift {
        guard zip(old.rows, new.rows).count(where: !=) > 2 else { return .none }
        let (before, after) = (old.edges, new.edges)
        let moved = before.indices.filter { before[$0] != after[$0] }
        let positions = Dictionary(grouping: moved) { before[$0] }
        var votes: [Int: Int] = [:]
        for row in moved {
            guard let edge = after[row], let matches = positions[edge], matches.count <= 8 else { continue }
            for match in matches { votes[match - row, default: 0] += 1 }
        }
        // Almost everything where it was means that only a part changed in place, such as a row under the pointer.
        let stayed = after.indices.count { after[$0] != nil && before[$0] == after[$0] }
        let changed = moved.count { after[$0] != nil }
        let inPlace = stayed >= changed * 3
        let ranking = votes.sorted { $0.value > $1.value }
        guard let best = ranking.first, best.value >= 8 else { return inPlace ? .none : .missing }
        if ranking.count > 1, ranking[1].value * 5 >= best.value * 3 { return inPlace ? .none : .ambiguous }
        return .by(best.key)
    }

    private static func stickyTop(_ old: [Int], _ new: [Int]) -> Int {
        zip(old, new).prefix { $0 == $1 }.count
    }

    /// Where the scrolling content ends. Below it there may be a bar that stays in place, whether its
    /// pixels stay the same or change with what passes behind it.
    private static func scrollingBottom(from old: [Int], to new: [Int], shift: Int) -> Int {
        let sticky = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        let lastMatch = (shift ..< old.count).last { old[$0] == new[$0 - shift] } ?? old.count - 1
        return min(old.count - sticky, lastMatch + 1)
    }
}
