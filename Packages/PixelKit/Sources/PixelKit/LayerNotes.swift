import CoreGraphics
import CoreText

/// The notes layers carry: how big they are and where they find room.
public extension ShotRenderer {
    /// Where each note goes. They keep out of the way of numbers, texts and one another.
    func noteFrames(of layers: [Layer], ruler: Ruler, canvas: CGRect) -> [Layer.ID: CGRect] {
        var taken = readouts(of: layers, ruler: ruler, canvas: canvas).map(\.frame)
        taken += layers.compactMap { layer in
            switch layer.content {
            case .text, .counter: layer.frame(renderer: self, canvas: canvas)
            default: nil
            }
        }
        var frames: [Layer.ID: CGRect] = [:]
        // The note of an arrow has a single good place, so those choose first.
        for layer in layers.filter({ $0.ends != nil }) + layers.filter({ $0.ends == nil }) {
            guard let size = noteSize(for: layer, canvas: canvas) else { continue }
            let places = notePlaces(for: layer, size: size, canvas: canvas)
            guard let first = places.first else { continue }
            let frame = places.first { place in canvas.contains(place) && !taken.contains { $0.intersects(place) } }
                ?? places.lazy.map { $0.kept(inside: canvas) }.first { place in !taken.contains { $0.intersects(place) } }
                ?? first.kept(inside: canvas)
            frames[layer.id] = frame
            taken.append(frame)
        }
        return frames
    }

    /// Nil for a layer without a note.
    internal func noteSize(for layer: Layer, canvas: CGRect) -> CGSize? {
        // A measurement says it next to its number.
        guard let label = layer.label, !label.isEmpty, !layer.isMeasurement else { return nil }
        return noteSize(of: label, style: layer.style, canvas: canvas)
    }

    private func noteSize(of label: String, style: Layer.Style, canvas: CGRect) -> CGSize {
        let padding = notePadding(textSize: noteTextSize(for: style))
        let size = noteBlock(label, style: style, canvas: canvas).size
        return CGSize(width: size.width + padding.width * 2, height: size.height + padding.height * 2)
    }

    internal func noteTextSize(for style: Layer.Style) -> CGFloat { (9 + style.lineWidth * 1.5) * scale }

    /// Around the text of a note, and around a text that is filled.
    internal func notePadding(textSize: CGFloat) -> CGSize {
        CGSize(width: (textSize * 0.6).rounded(), height: (textSize * 0.32).rounded())
    }

    /// The widest a line inside a note gets.
    internal func noteTextWidth(for style: Layer.Style, canvas: CGRect) -> CGFloat {
        min(260 * scale, canvas.width * 0.6)
    }

    internal func noteBlock(_ label: String, style: Layer.Style, canvas: CGRect) -> TextBlock {
        TextBlock(
            label, font: font(size: noteTextSize(for: style), isHandDrawn: style.isHandDrawn),
            color: style.color.contrasting, width: noteTextWidth(for: style, canvas: canvas)
        )
    }

    /// Best first.
    private func notePlaces(for layer: Layer, size: CGSize, canvas: CGRect) -> [CGRect] {
        func centered(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x: x - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height)
        }
        if let ends = layer.ends {
            let halfway = Bow(from: ends.from, to: ends.to, bend: layer.bend ?? 0).middle
            let middle = centered(halfway.x, halfway.y)
            // An arrow that leaves something has its tail busy.
            if case .line = layer.content { return [middle] }
            if layer.start != nil { return [middle] }
            let tail = ends.from
            let ahead = CGPoint(x: tail.x + (ends.to.x - tail.x) * 1000, y: tail.y + (ends.to.y - tail.y) * 1000)
            let behind = centered(tail.x, tail.y).edge(towards: ahead)
            let beside = [
                centered(tail.x, tail.y - size.height / 2), centered(tail.x, tail.y + size.height / 2),
                centered(tail.x - size.width / 2, tail.y), centered(tail.x + size.width / 2, tail.y),
            ]
            return [centered(tail.x * 2 - behind.x, tail.y * 2 - behind.y)]
                + beside.filter { !$0.insetBy(dx: 1, dy: 1).intersectsLine(from: tail, to: ends.to) }
        }
        let frame = layer.frame(renderer: self, canvas: canvas)
        let gap = (4 + layer.style.lineWidth / 2) * scale
        let right = centered(frame.maxX + gap + size.width / 2, frame.midY)
        let left = centered(frame.minX - gap - size.width / 2, frame.midY)
        let above = frame.minY - gap - size.height / 2
        let below = frame.maxY + gap + size.height / 2
        if case .counter = layer.content {
            return [right, left, centered(frame.midX, below), centered(frame.midX, above)]
        }
        let leading = frame.minX - layer.style.lineWidth * scale / 2 + size.width / 2
        let trailing = frame.maxX + layer.style.lineWidth * scale / 2 - size.width / 2
        let around = [
            centered(leading, above), centered(leading, below), centered(trailing, above), centered(trailing, below), right, left,
        ]
        // A crowded place pushes the note away, and covering the layer itself is the last resort.
        let farther = (1 ... 3).map { CGFloat($0) * (size.height + gap) }.flatMap { step in
            [
                centered(leading, above - step), centered(leading, below + step),
                centered(trailing, above - step), centered(trailing, below + step),
            ]
        }
        return around + farther + [centered(frame.minX + gap + size.width / 2, frame.minY + gap + size.height / 2)]
    }

    /// The tail for an arrow whose note has to find its own place: close to what it points at, over the calmest
    /// part of the picture and clear of everything else.
    internal func tail(
        pointingAt target: CGRect, noteSize size: CGSize, avoiding taken: [CGRect],
        crossing arrows: [(from: CGPoint, to: CGPoint)], canvas: CGRect, over pixels: PixelBuffer?
    ) -> CGPoint {
        let room = canvas.insetBy(dx: min(8 * scale, canvas.width / 8), dy: min(8 * scale, canvas.height / 8))
        let middle = CGPoint(x: target.midX, y: target.midY)
        var best: (cost: CGFloat, tail: CGPoint)?
        for distance in [52, 80, 120, 180, 260, 360] as [CGFloat] {
            for step in 0 ..< 24 {
                let angle = 2 * .pi * CGFloat(step) / 24
                let direction = CGPoint(x: middle.x + cos(angle) * 1e6, y: middle.y + sin(angle) * 1e6)
                let leaves = target.edge(towards: direction)
                let tail = CGPoint(x: leaves.x + cos(angle) * distance * scale, y: leaves.y + sin(angle) * distance * scale)
                let centered = CGRect(x: tail.x - size.width / 2, y: tail.y - size.height / 2, width: size.width, height: size.height)
                let edge = centered.edge(towards: direction)
                let note = centered.offsetBy(dx: edge.x - tail.x, dy: edge.y - tail.y)
                guard room.contains(note), !note.intersects(target) else { continue }
                let covered = taken.filter { $0.intersects(note) }.count
                let crossed = taken.filter { $0.intersectsLine(from: tail, to: leaves) }.count
                let tangled = arrows.filter {
                    note.intersectsLine(from: $0.from, to: $0.to) || Self.cross((tail, leaves), $0)
                }.count
                let cost = CGFloat(covered) * 10 + CGFloat(crossed + tangled) * 4 + distance / 200
                    + (pixels?.detail(in: note) ?? 0) * 8
                if cost < best?.cost ?? .infinity { best = (cost, tail) }
            }
        }
        if let best { return best.tail }
        // Nothing fits around it: point from the roomier side.
        let side = middle.x > canvas.midX ? room.minX + size.width : room.maxX - size.width
        return CGPoint(x: min(max(side, room.minX), room.maxX), y: min(max(middle.y, room.minY), room.maxY))
    }

    private static func cross(_ one: (from: CGPoint, to: CGPoint), _ other: (from: CGPoint, to: CGPoint)) -> Bool {
        func side(_ point: CGPoint, of line: (from: CGPoint, to: CGPoint)) -> CGFloat {
            (line.to.x - line.from.x) * (point.y - line.from.y) - (line.to.y - line.from.y) * (point.x - line.from.x)
        }
        return side(one.from, of: other) * side(one.to, of: other) < 0 && side(other.from, of: one) * side(other.to, of: one) < 0
    }
}

extension CGRect {
    func kept(inside canvas: CGRect) -> CGRect {
        CGRect(
            x: Swift.max(canvas.minX, Swift.min(minX, canvas.maxX - width)),
            y: Swift.max(canvas.minY, Swift.min(minY, canvas.maxY - height)), width: width, height: height
        )
    }

    func intersectsLine(from start: CGPoint, to end: CGPoint) -> Bool {
        // The part of the line still inside, cut by one side after the other.
        var entry: CGFloat = 0
        var exit: CGFloat = 1
        for (from, change, low, high) in [(start.x, end.x - start.x, minX, maxX), (start.y, end.y - start.y, minY, maxY)] {
            if change == 0 {
                if from < low || from > high { return false }
                continue
            }
            let crossings = [(low - from) / change, (high - from) / change].sorted()
            entry = Swift.max(entry, crossings[0])
            exit = Swift.min(exit, crossings[1])
        }
        return entry <= exit
    }
}

private extension PixelBuffer {
    /// How much of an area has something to look at, from 0 for plain colours and soft gradients to 1.
    func detail(in rect: CGRect) -> CGFloat {
        let cells = (columns: 16, rows: 8)
        var busy = 0
        for cell in 0 ..< cells.columns * cells.rows {
            let samples = (0 ..< 16).compactMap { sample in
                brightness(
                    x: Int(rect.minX + rect.width * (CGFloat(cell % cells.columns) + (CGFloat(sample % 4) + 0.5) / 4) / CGFloat(cells.columns)),
                    y: Int(rect.minY + rect.height * (CGFloat(cell / cells.columns) + (CGFloat(sample / 4) + 0.5) / 4) / CGFloat(cells.rows))
                )
            }
            if let darkest = samples.min(), let lightest = samples.max(), lightest - darkest > 0.1 { busy += 1 }
        }
        return CGFloat(busy) / CGFloat(cells.columns * cells.rows)
    }
}

/// How the words of a layer look, for a view where they are typed right on the picture.
public struct WritingArea {
    public let font: CTFont
    public let color: LayerColor
    public let lineHeight: CGFloat
    /// The words themselves, in image pixels. What surrounds them is already drawn.
    public let frame: CGRect
    /// Where lines break. Nil when only line breaks count.
    public let width: CGFloat?
}

public extension ShotRenderer {
    func writingArea(for layer: Layer, among layers: [Layer], ruler: Ruler, canvas: CGRect) -> WritingArea? {
        let textSize: CGFloat
        let color: LayerColor
        let frame: CGRect
        let padding: CGSize
        let width: CGFloat?
        if case let .text(string, origin) = layer.content {
            textSize = self.textSize(for: layer.style)
            color = layer.style.isFilled ? layer.style.color.contrasting : layer.style.color
            frame = textFrame(string, origin: origin, style: layer.style, width: layer.width)
            padding = textPadding(for: layer.style)
            width = layer.width.map { $0 - padding.width * 2 }
        } else {
            guard let note = noteFrames(of: layers, ruler: ruler, canvas: canvas)[layer.id] else { return nil }
            textSize = noteTextSize(for: layer.style)
            color = layer.style.color.contrasting
            frame = note
            padding = notePadding(textSize: textSize)
            width = noteTextWidth(for: layer.style, canvas: canvas)
        }
        let font = font(size: textSize, isHandDrawn: layer.style.isHandDrawn)
        return WritingArea(
            font: font, color: color, lineHeight: TextBlock.lineHeight(of: font),
            frame: frame.insetBy(dx: padding.width, dy: padding.height), width: width
        )
    }
}
