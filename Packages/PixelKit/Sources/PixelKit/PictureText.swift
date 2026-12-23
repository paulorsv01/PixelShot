import Foundation

/// The words on a picture, in the order people read them, and where each one is.
public struct PictureText: Codable, Hashable, Sendable {
    public struct Word: Codable, Hashable, Sendable {
        public let text: String
        public let rect: PixelRect

        public init(_ text: String, _ rect: PixelRect) {
            self.text = text
            self.rect = rect
        }
    }

    /// Words next to each other. What is far apart, such as two columns, makes two lines on the same height.
    public struct Line: Codable, Hashable, Sendable {
        public let words: [Word]
        /// On the same height as the line before it, like the cells of a table.
        public let isBesidePrevious: Bool

        public var text: String { spelled.text }
        public var rect: PixelRect { words.map(\.rect).union ?? PixelRect(x: 0, y: 0, width: 0, height: 0) }

        /// The text, and where each word is in it.
        var spelled: (text: String, ranges: [Range<String.Index>]) {
            var text = ""
            // Counted in bytes, which a string knows, and not in characters, which it has to look for from the start.
            var bytes: [Range<Int>] = []
            for word in words {
                if let before = text.last, let after = word.text.first, !(before.joinsWithoutSpace && after.joinsWithoutSpace) {
                    text += " "
                }
                let start = text.utf8.count
                text += word.text
                bytes.append(start ..< text.utf8.count)
            }
            return (text, bytes.map { text.utf8.index(text.startIndex, offsetBy: $0.lowerBound) ..< text.utf8.index(text.startIndex, offsetBy: $0.upperBound) })
        }

        /// Around every word that has a part in this range of `text`.
        func rect(of range: Range<String.Index>, in ranges: [Range<String.Index>]) -> PixelRect? {
            zip(words, ranges).filter { $0.1.overlaps(range) }.map(\.0.rect).union
        }
    }

    /// Something that was looked for, with all of the words it touches.
    public struct Match: Codable, Hashable, Sendable {
        public let text: String
        public let rect: PixelRect

        public init(text: String, rect: PixelRect) {
            self.text = text
            self.rect = rect
        }
    }

    public let lines: [Line]
    /// What QR codes and barcodes say.
    public let codes: [Match]

    init(lines: [Line], codes: [Match] = []) {
        self.lines = lines
        self.codes = codes
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        lines = try values.decode([Line].self, forKey: .lines)
        // Captures that were read before 0.4 don't have them.
        codes = try values.decodeIfPresent([Match].self, forKey: .codes) ?? []
    }

    public var isEmpty: Bool { lines.isEmpty && codes.isEmpty }

    /// Everything, ready to be pasted: the cells of a row are separated by tabs, and the codes come last.
    public var string: String {
        let written = lines.reduce(into: "") { text, line in
            if !text.isEmpty { text += line.isBesidePrevious ? "\t" : "\n" }
            text += line.text
        }
        return ([written] + codes.map(\.text)).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Looks past case and accents, because reading a picture gets those wrong more often than the letters.
    public func matches(_ query: String) -> [Match] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return lines.flatMap { line -> [Match] in
            let (text, ranges) = line.spelled
            return text.ranges(like: query).compactMap { range in
                line.rect(of: range, in: ranges).map { Match(text: String(text[range]), rect: $0) }
            }
        } + codes.filter { !$0.text.ranges(like: query).isEmpty }
    }

    /// The lines that are read together with the one at a point, or the code there. Nil where there is nothing to read.
    public func paragraph(at point: PixelPoint) -> PixelRect? {
        if let code = codes.first(where: { $0.rect.padded(by: 3).contains(point) }) { return code.rect }
        let rects = lines.map(\.rect)
        guard let index = rects.firstIndex(where: { $0.padded(by: 3).contains(point) }) else { return nil }
        var (first, last) = (index, index)
        while first > 0, rects[first].isRead(after: rects[first - 1]) { first -= 1 }
        while last < rects.count - 1, rects[last + 1].isRead(after: rects[last]) { last += 1 }
        return rects[first ... last].union
    }

    /// Only the words and the codes whose middle is inside of an area.
    public func inside(_ area: PixelRect) -> PictureText {
        PictureText(
            assembling: lines.flatMap(\.words).filter { area.contains($0.rect.middle) }, codes: codes.filter { area.contains($0.rect.middle) }
        )
    }
}

// MARK: - From words to lines

extension PictureText {
    /// Puts words that were read anywhere on a picture in order.
    ///
    /// Works from the places of the words and not from the lines Vision gives, which join neighbouring columns.
    public init(assembling words: [Word], codes: [Match] = []) {
        let blocks = Self.blocks(of: Self.rows(of: words))
        // Blocks that start on the same height are read from left to right.
        var waiting = blocks.sorted { ($0[0].bounds.y, $0[0].bounds.x) < ($1[0].bounds.y, $1[0].bounds.x) }
        var lines: [Line] = []
        while let first = waiting.first {
            let beside = waiting.filter { $0[0].bounds.isBeside(first[0].bounds) }.sorted { $0[0].bounds.x < $1[0].bounds.x }
            waiting.removeAll { block in beside.contains { $0[0].id == block[0].id } }
            let isRow = beside.allSatisfy { $0.count == 1 }
            for (index, block) in beside.enumerated() {
                lines += block.map { Line(words: $0.words, isBesidePrevious: isRow && index > 0) }
            }
        }
        self.init(lines: lines, codes: codes)
    }

    private struct Row {
        let id: Int
        var words: [Word]
        var bounds: PixelRect
    }

    /// Words follow each other until there is a gap wider than they are tall. A space is about a third of that.
    private static func rows(of words: [Word]) -> [Row] {
        var rows: [Row] = []
        for word in words.sorted(by: { $0.rect.x < $1.rect.x }) {
            let closest = rows.indices.filter { index in
                guard let last = rows[index].words.last?.rect, last.isBeside(word.rect) else { return false }
                let height = max(last.height, word.rect.height)
                return (-height / 2 ... height).contains(word.rect.x - last.maxX)
            }.min { abs(word.rect.x - rows[$0].bounds.maxX) < abs(word.rect.x - rows[$1].bounds.maxX) }
            if let closest {
                rows[closest].words.append(word)
                rows[closest].bounds = rows[closest].bounds.union(word.rect)
            } else {
                rows.append(Row(id: rows.count, words: [word], bounds: word.rect))
            }
        }
        return rows
    }

    /// Lines of about the same size right under each other, which are read before what is next to them.
    private static func blocks(of rows: [Row]) -> [[Row]] {
        var blocks: [[Row]] = []
        for row in rows.sorted(by: { $0.bounds.y < $1.bounds.y }) {
            let above = blocks.firstIndex { block in
                block.last.map { row.bounds.isRead(after: $0.bounds) } ?? false
            }
            if let above { blocks[above].append(row) } else { blocks.append([row]) }
        }
        return blocks
    }
}

extension PixelRect {
    var middle: PixelPoint { PixelPoint(x: x + width / 2, y: y + height / 2) }

    func union(_ other: PixelRect) -> PixelRect {
        PixelRect(minX: min(x, other.x), minY: min(y, other.y), maxX: max(maxX, other.maxX), maxY: max(maxY, other.maxY))
    }

    /// Shares at least half of the height of the smaller one.
    func isBeside(_ other: PixelRect) -> Bool {
        (min(maxY, other.maxY) - max(y, other.y)) * 2 >= min(height, other.height)
    }

    /// Right under the other line and about as tall.
    func isRead(after line: PixelRect) -> Bool {
        let (small, large) = (min(line.height, height), max(line.height, height))
        let gap = y - line.maxY
        return Double(large) <= Double(small) * 1.6 && gap > -small / 2 && Double(gap) < Double(small) * 0.9
            && min(line.maxX, maxX) > max(line.x, x)
    }

    public func padded(by distance: Int) -> PixelRect {
        PixelRect(minX: x - distance, minY: y - distance, maxX: maxX + distance, maxY: maxY + distance)
    }

    /// How much of the smaller one is covered by the other, from 0 to 1.
    func overlap(_ other: PixelRect) -> Double {
        guard let shared = intersection(other) else { return 0 }
        return Double(shared.width * shared.height) / Double(max(1, min(width * height, other.width * other.height)))
    }
}

extension Collection<PixelRect> {
    var union: PixelRect? { first.map { first in dropFirst().reduce(first) { $0.union($1) } } }
}

extension String {
    /// Every place where something is written, whatever its case and accents.
    func ranges(like query: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var start = startIndex
        while let range = range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: start ..< endIndex) {
            found.append(range)
            start = range.upperBound
        }
        return found
    }
}

private extension Character {
    /// Chinese, Japanese and Thai are written without spaces between the words.
    var joinsWithoutSpace: Bool {
        guard let value = unicodeScalars.first?.value else { return false }
        return switch value {
        case 0x0E00 ... 0x0E7F, 0x2E80 ... 0x30FF, 0x31F0 ... 0x31FF, 0x3400 ... 0x9FFF, 0xF900 ... 0xFAFF, 0xFF00 ... 0xFFEF, 0x20000 ... 0x3FFFF: true
        default: false
        }
    }
}
