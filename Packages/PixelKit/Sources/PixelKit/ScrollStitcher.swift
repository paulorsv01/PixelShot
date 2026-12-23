import CoreGraphics

/// Joins frames of a scrolling region into one tall image, whichever way it is scrolled.
///
/// What scrolled is found again in the next frame because its pixels don't change, only their position. That is looked for in
/// narrow columns, since a wallpaper or a list next to the page may stay where it is. When the match is missing or could be in
/// two places the frame is refused, so the result never skips or repeats content without the caller knowing.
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

    /// A moment to go back to. The rows of then are still the first ones later on, so it doesn't keep them again.
    public struct Checkpoint: Sendable {
        fileprivate let down: ScrollStrand.Checkpoint
        fileprivate let up: ScrollStrand.Checkpoint
        fileprivate let growsUp: Bool
    }

    public static let maxHeight = 60_000

    public let width: Int
    /// Whether the last rows that were added are over the others, as in a chat, which is read from its end.
    public private(set) var growsUp = false
    private let colorSpace: CGColorSpace?
    private let frameHeight: Int
    /// Both start with the first frame. This one goes on under it.
    private var down: ScrollStrand
    /// And this one over it, upside down.
    private var up: ScrollStrand

    public init?(_ first: CGImage) {
        guard let buffer = PixelBuffer(first) else { return nil }
        width = buffer.width
        frameHeight = buffer.height
        colorSpace = first.colorSpace
        let frame = ScrollFrame(buffer)
        down = ScrollStrand(frame, width: width)
        up = ScrollStrand(frame.upsideDown, width: width)
    }

    public var height: Int { down.height + rowsAbove }
    private var rowsAbove: Int { up.height - frameHeight }

    public mutating func add(_ image: CGImage) -> Outcome {
        guard height < Self.maxHeight else { return .full }
        guard let buffer = PixelBuffer(image), buffer.width == width, buffer.height == frameHeight else { return .lost }
        let frame = ScrollFrame(buffer)
        let first = extend(up: growsUp, with: frame)
        if case .appended = first { return .appended(rows: first.rows) }
        if first == .unchanged { return .unchanged }
        // It isn't further that way, but it may be past the other end.
        let second = extend(up: !growsUp, with: frame)
        switch (first, second) {
        case (_, .appended):
            growsUp.toggle()
            return .appended(rows: second.rows)
        case (.behind, _), (_, .behind), (_, .unchanged): return .unchanged
        case (.ambiguous, _), (_, .ambiguous): return .ambiguous
        default: return .lost
        }
    }

    public var checkpoint: Checkpoint { Checkpoint(down: down.checkpoint, up: up.checkpoint, growsUp: growsUp) }

    public mutating func restore(_ checkpoint: Checkpoint) {
        down.restore(checkpoint.down)
        up.restore(checkpoint.up)
        growsUp = checkpoint.growsUp
    }

    public func makeImage() -> CGImage? { image(of: 0 ..< height) }

    /// A small picture of the rows around the last ones that were added, enough to see where the capture is.
    public func tail(rows: Int, maxPixels: Int) -> CGImage? {
        let count = min(rows, height)
        guard let image = image(of: growsUp ? 0 ..< count : height - count ..< height) else { return nil }
        return try? ImageFile.resized(image, maxPixels: maxPixels)
    }

    // MARK: - Private

    private mutating func extend(up isUp: Bool, with frame: ScrollFrame) -> ScrollStrand.Outcome {
        isUp ? up.add(frame.upsideDown) : down.add(frame)
    }

    private func image(of rows: Range<Int>) -> CGImage? {
        // Where both have grown they meet in the middle of the first frame, away from its bars.
        let middle = rowsAbove == 0 ? 0 : down.height == frameHeight ? height : rowsAbove + frameHeight / 2
        let above = rows.clamped(to: 0 ..< middle), below = rows.clamped(to: middle ..< height)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(rows.count * width * 4)
        if !above.isEmpty {
            bytes += up.bytes(of: up.height - above.upperBound ..< up.height - above.lowerBound).upsideDown(rowLength: width * 4)
        }
        if !below.isEmpty { bytes += down.bytes(of: below.lowerBound - rowsAbove ..< below.upperBound - rowsAbove) }
        return PixelBuffer(width: width, height: rows.count, bytes: bytes).makeImage(colorSpace: colorSpace)
    }
}

/// A page that only grows at its end.
private struct ScrollStrand: Sendable {
    enum Outcome: Hashable {
        case unchanged, lost, ambiguous
        case appended(Int)
        /// Before the frame that reached furthest.
        case behind

        var rows: Int { if case let .appended(rows) = self { rows } else { 0 } }
    }

    struct Checkpoint: Sendable {
        let reference: ScrollFrame
        let position: Int
        let covered: Int
        let latest: Latest?
    }

    /// The frame that reached furthest, while it still overlaps the reference enough to be found in it.
    struct Latest: Sendable {
        let frame: ScrollFrame
        let match: ScrollFrame.Match
    }

    /// What the next frames are compared with, and where its top is in the page.
    private var reference: ScrollFrame
    private var position = 0
    private var latest: Latest?
    /// Finished rows. The rest comes from the reference and the latest frame.
    private var finished: [UInt8] = []
    private var covered = 0
    private let rowLength: Int

    init(_ first: ScrollFrame, width: Int) {
        reference = first
        rowLength = width * 4
    }

    var height: Int { position + (latest?.match.shift ?? 0) + reference.height }

    mutating func add(_ next: ScrollFrame) -> Outcome {
        switch reference.shift(to: next) {
        case .none: return latest == nil ? .unchanged : .behind
        case let .by(rows): return accept(next, movedBy: rows)
        case .ambiguous where latest == nil: return .ambiguous
        case .missing where latest == nil: return .lost
        case .ambiguous, .missing:
            // Too far from the reference, but maybe not from the last one.
            if let latest { advance(to: latest) }
            return add(next)
        }
    }

    var checkpoint: Checkpoint { Checkpoint(reference: reference, position: position, covered: covered, latest: latest) }

    mutating func restore(_ checkpoint: Checkpoint) {
        (reference, position, covered) = (checkpoint.reference, checkpoint.position, checkpoint.covered)
        latest = checkpoint.latest
        finished.removeSubrange((covered * rowLength)...)
    }

    func bytes(of rows: Range<Int>) -> [UInt8] {
        let done = rows.clamped(to: 0 ..< covered)
        var bytes = Array(finished[done.lowerBound * rowLength ..< done.upperBound * rowLength])
        func take(_ frame: ScrollFrame, at top: Int, _ range: Range<Int>) {
            let range = rows.clamped(to: range)
            if !range.isEmpty { bytes += frame.bytes(of: range.lowerBound - top ..< range.upperBound - top) }
        }
        let seam = latest.map { max(covered, position + $0.match.seam) } ?? height
        take(reference, at: position, covered ..< seam)
        if let latest { take(latest.frame, at: position + latest.match.shift, seam ..< height) }
        return bytes
    }

    private mutating func accept(_ next: ScrollFrame, movedBy shift: Int) -> Outcome {
        let before = latest?.match.shift ?? 0
        guard shift != before else { return .unchanged }
        guard shift > before else { return .behind }
        let match = reference.match(next, movedBy: shift)
        guard match.canBeJoined else {
            // Starting inside of a header that stays in place would paste it in the middle of the page.
            guard let latest else { return .lost }
            advance(to: latest)
            return accept(next, movedBy: shift - latest.match.shift)
        }
        // Each seam cuts a wallpaper, so there are only as many as it takes.
        if match.isFar { advance(to: Latest(frame: next, match: match)) } else { latest = Latest(frame: next, match: match) }
        return .appended(shift - before)
    }

    /// Finishes the rows of the reference that the frame continues, which then takes its place.
    private mutating func advance(to next: Latest) {
        let seam = max(covered, position + next.match.seam)
        finished += reference.bytes(of: covered - position ..< seam - position)
        covered = seam
        position += next.match.shift
        reference = next.frame
        latest = nil
    }
}

/// One frame and what identifies each part of it.
private struct ScrollFrame: Sendable {
    /// Where a frame continues another one.
    struct Match: Sendable {
        let shift: Int
        /// The rows that scroll in both, without the bars over and under them.
        let top: Int, bottom: Int
        /// The first row, in the older frame, that is taken from the newer one. Away from both ends when there is room, because that
        /// is where things float over the page.
        var seam: Int { min(max(top + (bottom - top) * 3 / 4, shift + top), bottom) }
        var canBeJoined: Bool { shift + top <= bottom }
        var isFar: Bool { shift * 2 >= bottom - top }
    }

    enum Shift: Hashable {
        case none, missing, ambiguous
        case by(Int)
    }

    let height: Int
    private let buffer: PixelBuffer
    private let isUpsideDown: Bool
    /// Where the contrast is strong, as around letters. A wallpaper, what shines through a bubble and the last bit of a color,
    /// which may be another one in each frame, don't get in there.
    private let outlines: ScrollMarks
    /// Every pixel, for what is too faint to have an outline.
    private let pixels: ScrollMarks

    init(_ buffer: PixelBuffer) {
        // Overlay scroll bars sit on the right edge and move on their own.
        let used = buffer.width - min(buffer.width / 10, 32)
        let columnWidth = max(32, (used + 31) / 32), columns = max(1, used / columnWidth)
        var outlines: [UInt64] = [], pixels: [UInt64] = []
        outlines.reserveCapacity(columns * buffer.height)
        pixels.reserveCapacity(columns * buffer.height)
        buffer.bytes.withUnsafeBytes { bytes in
            let colors = bytes.bindMemory(to: UInt32.self)
            for y in 0 ..< buffer.height {
                let row = y * buffer.width
                var before = Self.brightness(colors[row])
                for column in 0 ..< columns {
                    let start = row + column * columnWidth
                    var outline: UInt64 = 0, tile = ScrollMarks.seed
                    for pixel in start ..< (column == columns - 1 ? row + used : start + columnWidth) {
                        let color = colors[pixel], brightness = Self.brightness(color)
                        if abs(brightness - before) > 96 { outline = ScrollMarks.mix(outline, UInt64(pixel - start + 1)) }
                        before = brightness
                        tile = ScrollMarks.mix(tile, UInt64(color))
                    }
                    outlines.append(outline)
                    pixels.append(tile)
                }
            }
        }
        self.buffer = buffer
        height = buffer.height
        isUpsideDown = false
        self.outlines = ScrollMarks(tiles: outlines, columns: columns)
        self.pixels = ScrollMarks(tiles: pixels, columns: columns)
    }

    private init(turning frame: ScrollFrame) {
        buffer = frame.buffer
        height = frame.height
        isUpsideDown = !frame.isUpsideDown
        outlines = frame.outlines.upsideDown
        pixels = frame.pixels.upsideDown
    }

    var upsideDown: ScrollFrame { ScrollFrame(turning: self) }

    func bytes(of rows: Range<Int>) -> [UInt8] {
        let rowLength = buffer.width * 4
        guard isUpsideDown else { return Array(buffer.bytes[rows.lowerBound * rowLength ..< rows.upperBound * rowLength]) }
        return Array(buffer.bytes[(height - rows.upperBound) * rowLength ..< (height - rows.lowerBound) * rowLength])
            .upsideDown(rowLength: rowLength)
    }

    func shift(to next: ScrollFrame) -> Shift {
        let outlined = outlines.shift(to: next.outlines)
        if case .by = outlined { return outlined }
        let exact = pixels.shift(to: next.pixels)
        if case let .by(rows) = exact, outlines.agree(with: next.outlines, movedBy: rows) { return exact }
        return outlined == .none && outlines.isEmpty ? exact : outlined
    }

    func match(_ next: ScrollFrame, movedBy shift: Int) -> Match {
        outlines.isEmpty ? pixels.match(next.pixels, movedBy: shift) : outlines.match(next.outlines, movedBy: shift)
    }

    private static func brightness(_ color: UInt32) -> Int { Int(color & 0xFF) + Int(color >> 8 & 0xFF) + Int(color >> 16 & 0xFF) }
}

/// What can be found again in another frame, in narrow columns.
private struct ScrollMarks: Sendable {
    /// The narrow ones and, as the last one, the whole row, which tells things apart that are only different in their width.
    private let columns: Int
    /// What is in each column of each row, one row after another.
    private let tiles: [UInt64]
    /// The same together with the rows around it, for each tile that differs from the one above. Zero for the others, because
    /// inside of a plain block all of them are alike.
    private let marks: [UInt64]
    let isEmpty: Bool

    init(tiles narrow: [UInt64], columns: Int) {
        var tiles: [UInt64] = []
        tiles.reserveCapacity(narrow.count / columns * (columns + 1))
        for start in stride(from: 0, to: narrow.count, by: columns) {
            let row = narrow[start ..< start + columns]
            tiles += row
            tiles.append(row.reduce(Self.seed, Self.mix))
        }
        self.init(columns: columns + 1, tiles: tiles)
    }

    private init(columns: Int, tiles: [UInt64]) {
        var marks = [UInt64](repeating: 0, count: tiles.count)
        for y in 2 ..< max(tiles.count / columns - 3, 2) {
            for column in 0 ..< columns {
                let tile = y * columns + column
                guard tiles[tile] != tiles[tile - columns] else { continue }
                var mark = Self.mix(Self.seed, UInt64(column))
                for near in y - 2 ... y + 3 { mark = Self.mix(mark, tiles[near * columns + column]) }
                marks[tile] = max(mark, 1)
            }
        }
        (self.columns, self.tiles, self.marks, isEmpty) = (columns, tiles, marks, marks.allSatisfy { $0 == 0 })
    }

    var upsideDown: ScrollMarks {
        var turned: [UInt64] = []
        turned.reserveCapacity(tiles.count)
        for start in stride(from: tiles.count - columns, through: 0, by: -columns) { turned += tiles[start ..< start + columns] }
        return ScrollMarks(columns: columns, tiles: turned)
    }

    /// Everything that isn't where it was votes for how far it moved, if it is the only one of its kind. What appears all over the
    /// place, such as the lines of a list, says nothing about the distance.
    func shift(to next: ScrollMarks) -> ScrollFrame.Shift {
        let repeated = -1, still = -2
        var places: [UInt64: Int] = [:]
        places.reserveCapacity(marks.count / 2)
        for tile in marks.indices where marks[tile] != 0 {
            // A wallpaper with a pattern shows up again wherever something moved away.
            if marks[tile] == next.marks[tile] { places[marks[tile]] = still } else if let place = places[marks[tile]] {
                if place != still { places[marks[tile]] = repeated }
            } else { places[marks[tile]] = tile / columns }
        }
        var votes: [Int: (tiles: Int, rows: Int, last: Int)] = [:]
        var stayed = 0, undecided = 0
        var changes = [Int](repeating: 0, count: tiles.count / columns)
        for tile in next.marks.indices where next.marks[tile] != 0 {
            guard next.marks[tile] != marks[tile] else { stayed += 1; continue }
            let place = places[next.marks[tile]]
            guard place != still else { continue }
            let row = tile / columns
            changes[row] += 1
            guard let place else { continue }
            guard place != repeated else { undecided += 1; continue }
            let vote = votes[place - row] ?? (0, 0, -1)
            votes[place - row] = (vote.tiles + 1, vote.rows + (vote.last == row ? 0 : 1), row)
        }
        // Almost everything where it was means that only a part changed in place, such as a row under the pointer.
        let changed = changes.reduce(0, +), isInPlace = stayed >= changed * 3
        let ranking = votes.sorted { $0.value.tiles > $1.value.tiles }
        guard let best = ranking.first(where: { shift, vote in
            // The rest of the change is what the wallpaper shows and hides. A light that goes from one row of a list to another takes
            // the shape of its icon along, but never most of the change.
            let visible = changes[changes.indices.clamped(to: -shift ..< changes.count - shift)].reduce(0, +)
            return vote.rows >= 6 && vote.tiles * 5 >= visible * (isInPlace ? 2 : 1)
        }) else { return isInPlace ? .none : undecided > changed / 4 ? .ambiguous : .missing }
        let second = ranking.first { $0.key != best.key }
        if let second, second.value.tiles * 5 >= best.value.tiles * 3 { return isInPlace ? .none : .ambiguous }
        return .by(best.key)
    }

    /// Whether most of what changed is where it would be after moving that far.
    func agree(with next: ScrollMarks, movedBy shift: Int) -> Bool {
        var changed = 0, explained = 0
        for tile in next.marks.indices where next.marks[tile] != 0 && next.marks[tile] != marks[tile] {
            guard marks.indices.contains(tile + shift * columns) else { continue }
            changed += 1
            if marks[tile + shift * columns] == next.marks[tile] { explained += 1 }
        }
        return explained * 2 >= changed
    }

    func match(_ next: ScrollMarks, movedBy shift: Int) -> ScrollFrame.Match {
        let height = tiles.count / columns
        func isStill(_ row: Int) -> Bool { tiles[row * columns + columns - 1] == next.tiles[row * columns + columns - 1] }
        let top = (0 ..< height).prefix(while: isStill).count
        let still = (0 ..< height).reversed().prefix(while: isStill).count
        // Under the last thing that moved there may be a bar that stays, even when it changes with what passes behind it.
        let last = (shift ..< height).last { row in
            (0 ..< columns).contains { column in
                let old = row * columns + column, new = (row - shift) * columns + column
                return marks[old] != 0 && marks[old] == next.marks[new] && marks[old] != next.marks[old]
            }
        }
        return ScrollFrame.Match(shift: shift, top: top, bottom: min(height - still, last.map { $0 + 1 } ?? height))
    }

    static let seed: UInt64 = 0x9E37_79B9_7F4A_7C15

    static func mix(_ hash: UInt64, _ value: UInt64) -> UInt64 {
        let mixed = (hash ^ value) &* 0xBF58_476D_1CE4_E5B9
        return mixed ^ (mixed >> 29)
    }
}

private extension [UInt8] {
    func upsideDown(rowLength: Int) -> [UInt8] {
        var turned: [UInt8] = []
        turned.reserveCapacity(count)
        for start in stride(from: count - rowLength, through: 0, by: -rowLength) { turned += self[start ..< start + rowLength] }
        return turned
    }
}
