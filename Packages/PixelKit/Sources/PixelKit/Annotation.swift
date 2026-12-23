import CoreGraphics
import Foundation

/// A layer written by hand or by a script, such as `{"type": "arrow", "from": [10, 10], "to": [80, 40]}`.
/// The stored document has its own format, which can change without breaking anyone's scripts.
public struct Annotation: Codable, Hashable, Sendable {
    /// Where an arrow or a line ends: a point, or another annotation and optionally a place inside of it.
    enum End: Codable, Hashable {
        case point(CGPoint)
        case annotation(String, place: CGPoint?)

        private enum Key: String, CodingKey { case id, at }

        init(from decoder: any Decoder) throws {
            if let id = try? decoder.singleValueContainer().decode(String.self) {
                self = .annotation(id, place: nil)
            } else if let values = try? decoder.container(keyedBy: Key.self) {
                self = try .annotation(
                    values.decode(String.self, forKey: .id), place: values.decodeIfPresent(Pair.self, forKey: .at)?.point
                )
            } else {
                self = try .point(Pair(from: decoder).point)
            }
        }

        func encode(to encoder: any Encoder) throws {
            switch self {
            case let .point(point): try Pair(point).encode(to: encoder)
            case let .annotation(id, nil):
                var value = encoder.singleValueContainer()
                try value.encode(id)
            case let .annotation(id, place?):
                var values = encoder.container(keyedBy: Key.self)
                try values.encode(id, forKey: .id)
                try values.encode([place.x, place.y].map { ($0 * 1000).rounded() / 1000 }, forKey: .at)
            }
        }
    }

    enum Action: Hashable {
        /// An arrow without `from` finds its own place, and a counter without a number takes the next one.
        case draw(Layer, from: End?, to: End?, isNumbered: Bool)
        case delete
    }

    let id: String?
    let action: Action

    private enum Key: String, CodingKey, CaseIterable {
        case id, type, from, to, bend, rect, zoom, at, text, label, width, number, points, axis, position
        case color, lineWidth, filled, handDrawn, erased
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue _: Int) { nil }
    }

    private enum Kind: String, Codable, CaseIterable {
        case arrow, line, rectangle, ellipse, text, counter, highlight, freehand, redaction, spotlight, loupe, picture, distance, bounds, guide
        case delete

        init(_ content: Layer.Content) {
            self = switch content {
            case .arrow: .arrow
            case .line: .line
            case .rectangle: .rectangle
            case .ellipse: .ellipse
            case .text: .text
            case .counter: .counter
            case .highlight: .highlight
            case .freehand: .freehand
            case .redaction: .redaction
            case .spotlight: .spotlight
            case .loupe: .loupe
            case .picture: .picture
            case .distance: .distance
            case .bounds: .bounds
            case .guide: .guide
            }
        }
    }

    /// What people call an annotation in a message.
    static func description(of layer: Layer) -> String { "\(Kind(layer.content).rawValue) \"\(layer.scriptName)\"" }

    /// `[x, y]`, to a tenth of a pixel.
    private struct Pair: Codable {
        let point: CGPoint

        init(_ point: CGPoint) { self.point = point }

        init(from decoder: any Decoder) throws {
            let numbers = try decoder.singleValueContainer().decode([CGFloat].self)
            guard numbers.count == 2 else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Expected [x, y]"))
            }
            point = CGPoint(x: numbers[0], y: numbers[1])
        }

        func encode(to encoder: any Encoder) throws {
            try [point.x, point.y].map(Annotation.tenth).encode(to: encoder)
        }
    }

    private static func tenth(_ value: CGFloat) -> CGFloat { (value * 10).rounded() / 10 }

    // MARK: - Reading

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        func refuse(_ key: Key, _ reason: String) -> DecodingError {
            .dataCorruptedError(forKey: key, in: values, debugDescription: reason)
        }
        func choice<T: RawRepresentable & CaseIterable>(_ key: Key, _: T.Type) throws -> T where T.RawValue == String {
            let name = try values.decode(String.self, forKey: key)
            if let choice = T(rawValue: name) { return choice }
            throw refuse(key, "There is no \"\(name)\". Use one of: \(T.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        // A field with a typo would otherwise be left out of the picture without a word.
        let written = try decoder.container(keyedBy: AnyKey.self)
        if let unknown = written.allKeys.first(where: { Key(stringValue: $0.stringValue) == nil }) {
            throw DecodingError.dataCorruptedError(
                forKey: unknown, in: written,
                debugDescription: "There is no such field. Use some of: \(Key.allCases.map(\.stringValue).joined(separator: ", "))"
            )
        }
        id = try values.decodeIfPresent(String.self, forKey: .id)
        let kind = try choice(.type, Kind.self)
        func point(_ key: Key) throws -> CGPoint { try values.decode(Pair.self, forKey: key).point }
        func rect() throws -> CGRect {
            let numbers = try values.decode([CGFloat].self, forKey: .rect)
            guard numbers.count == 4, numbers[2] > 0, numbers[3] > 0 else { throw refuse(.rect, "Expected [x, y, width, height]") }
            return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        }
        let label = try values.decodeIfPresent(String.self, forKey: .label)
        if label != nil, kind == .text { throw refuse(.label, "A text has no label, write everything in \"text\"") }

        var from: End?
        var to: End?
        if kind == .arrow || kind == .line {
            to = try values.decode(End.self, forKey: .to)
            from = try values.decodeIfPresent(End.self, forKey: .from)
            if from == nil, kind == .line { throw refuse(.from, "A line needs both ends") }
            if from == nil, label?.isEmpty != false {
                throw refuse(.from, "An arrow needs a place to leave from, or a \"label\", which finds one by itself")
            }
        }
        let number = try values.decodeIfPresent(Int.self, forKey: .number)
        let content: Layer.Content
        switch kind {
        case .delete:
            guard id != nil else { throw refuse(.id, "Say which annotation to delete") }
            action = .delete
            return
        // Their ends are resolved together with everything else, because they may name what comes later.
        case .arrow: content = .arrow(from: .zero, to: .zero)
        case .line: content = .line(from: .zero, to: .zero)
        case .distance: content = try .distance(from: point(.from), to: point(.to))
        case .rectangle: content = try .rectangle(rect())
        case .ellipse: content = try .ellipse(rect())
        case .highlight: content = try .highlight(rect())
        case .redaction: content = try .redaction(rect())
        case .spotlight: content = try .spotlight(rect())
        case .loupe:
            let zoom = try values.decodeIfPresent(CGFloat.self, forKey: .zoom) ?? 2
            guard Loupe.zooms.contains(zoom) else { throw refuse(.zoom, "Expected from 1.25 to 8") }
            content = try .loupe(Loupe(rect(), center: values.contains(.at) ? point(.at) : nil, zoom: zoom))
        case .picture: throw refuse(.type, "Only people can put a picture here, in the editor")
        case .bounds: content = try .bounds(PixelRect(rect().integral))
        case .text: content = try .text(values.decode(String.self, forKey: .text), origin: point(.at))
        case .counter: content = try .counter(center: point(.at), number: number ?? 0)
        case .freehand: content = try .freehand(values.decode([Pair].self, forKey: .points).map(\.point))
        case .guide: content = try .guide(choice(.axis, EdgeDetector.Axis.self), position: values.decode(Int.self, forKey: .position))
        }
        var style = Layer.Style()
        if values.contains(.color) { style.color = try choice(.color, LayerColor.self) }
        style.lineWidth = try values.decodeIfPresent(CGFloat.self, forKey: .lineWidth) ?? style.lineWidth
        style.isFilled = try values.decodeIfPresent(Bool.self, forKey: .filled) ?? style.isFilled
        style.isHandDrawn = try values.decodeIfPresent(Bool.self, forKey: .handDrawn) ?? style.isHandDrawn
        if try values.decodeIfPresent(Bool.self, forKey: .erased) == true {
            guard kind == .redaction else { throw refuse(.erased, "Only a redaction can be erased") }
            style.redaction = .erased
        }
        guard style.lineWidth > 0 else { throw refuse(.lineWidth, "Expected more than 0") }
        var layer = Layer(content: content, style: style, label: label)
        layer.name = id
        if let bend = try values.decodeIfPresent(CGFloat.self, forKey: .bend) {
            guard kind == .arrow || kind == .line else { throw refuse(.bend, "Only arrows and lines bend") }
            guard (-1 ... 1).contains(bend) else { throw refuse(.bend, "Expected from -1 to 1") }
            layer.bend = bend == 0 ? nil : bend
        }
        if kind == .text {
            layer.width = try values.decodeIfPresent(CGFloat.self, forKey: .width)
            if let width = layer.width, width <= 0 { throw refuse(.width, "Expected more than 0") }
        }
        action = .draw(layer, from: from, to: to, isNumbered: number != nil)
    }

    // MARK: - Writing

    init(_ layer: Layer, names: [Layer.ID: String]) {
        id = names[layer.id]
        func end(_ anchor: Layer.Anchor?, _ point: CGPoint) -> End {
            guard let anchor, let name = names[anchor.layer] else { return .point(point) }
            return .annotation(name, place: anchor.place)
        }
        let ends = layer.ends
        action = .draw(
            layer, from: ends.map { end(layer.start, $0.from) }, to: ends.map { end(layer.end, $0.to) }, isNumbered: true
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encodeIfPresent(id, forKey: .id)
        guard case let .draw(layer, from, to, isNumbered) = action else { return try values.encode(Kind.delete, forKey: .type) }
        try values.encode(Kind(layer.content), forKey: .type)
        switch layer.content {
        case .arrow, .line: break
        case let .distance(from, to):
            try values.encode(Pair(from), forKey: .from)
            try values.encode(Pair(to), forKey: .to)
        case let .rectangle(rect), let .ellipse(rect), let .highlight(rect), let .redaction(rect), let .spotlight(rect):
            let rect = rect.standardized
            try values.encode([rect.minX, rect.minY, rect.width, rect.height].map(Self.tenth), forKey: .rect)
        case let .loupe(loupe):
            try values.encode([loupe.source.minX, loupe.source.minY, loupe.source.width, loupe.source.height].map(Self.tenth), forKey: .rect)
            try values.encode(Pair(loupe.center), forKey: .at)
            try values.encode((loupe.zoom * 100).rounded() / 100, forKey: .zoom)
        case let .picture(picture):
            try values.encode([picture.frame.minX, picture.frame.minY, picture.frame.width, picture.frame.height].map(Self.tenth), forKey: .rect)
        case let .bounds(rect):
            try values.encode([rect.x, rect.y, rect.width, rect.height], forKey: .rect)
        case let .text(string, origin):
            try values.encode(string, forKey: .text)
            try values.encode(Pair(origin), forKey: .at)
            try values.encodeIfPresent(layer.width.map(Self.tenth), forKey: .width)
        case let .counter(center, number):
            try values.encode(Pair(center), forKey: .at)
            if isNumbered { try values.encode(number, forKey: .number) }
        case let .freehand(points):
            try values.encode(points.map { Pair($0) }, forKey: .points)
        case let .guide(axis, position):
            try values.encode(axis, forKey: .axis)
            try values.encode(position, forKey: .position)
        }
        try values.encodeIfPresent(from, forKey: .from)
        try values.encodeIfPresent(to, forKey: .to)
        try values.encodeIfPresent(layer.bend.map { ($0 * 1000).rounded() / 1000 }, forKey: .bend)
        try values.encodeIfPresent(layer.label, forKey: .label)
        try values.encode(layer.style.color, forKey: .color)
        try values.encode(Self.tenth(layer.style.lineWidth), forKey: .lineWidth)
        if layer.style.isErased { try values.encode(true, forKey: .erased) }
        if layer.style.isFilled { try values.encode(true, forKey: .filled) }
        if layer.style.isHandDrawn { try values.encode(true, forKey: .handDrawn) }
    }
}

/// An annotation that names another one that doesn't exist, or that nothing can be tied to.
public struct UnknownAnnotation: LocalizedError {
    let id: String
    let known: [String]

    public var errorDescription: String? {
        "There is no annotation \"\(id)\" here. "
            + (known.isEmpty ? "There is none that could be used." : "These could be used: \(known.joined(separator: ", ")).")
    }
}

public extension ShotDocument {
    /// What is on the picture, in the format scripts write. What a person drew goes by the start of its identifier.
    var annotations: [Annotation] {
        let names = Dictionary(layers.map { ($0.id, $0.scriptName) }) { first, _ in first }
        return layers.map { Annotation($0, names: names) }
    }

    /// Adds annotations in order. One with an `id` that already exists takes its place, and what points at it follows.
    /// Changes nothing when it throws.
    mutating func apply(_ annotations: [Annotation], to image: CGImage, renderer: ShotRenderer) throws {
        let canvas = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var document = self
        func index(of id: String) throws -> Int {
            guard let index = document.layers.lastIndex(where: { $0.scriptName == id }) else {
                throw UnknownAnnotation(id: id, known: document.layers.map(\.scriptName))
            }
            return index
        }

        var tied: [(layer: Layer.ID, from: Annotation.End?, to: Annotation.End)] = []
        for annotation in annotations {
            guard case .draw(var layer, let from, let to, let isNumbered) = annotation.action else {
                try document.layers.remove(at: index(of: annotation.id ?? ""))
                continue
            }
            let existing = annotation.id.flatMap { try? index(of: $0) }
            if let existing { layer.id = document.layers[existing].id }
            if case let .counter(center, _) = layer.content, !isNumbered {
                if let existing, case let .counter(_, number) = document.layers[existing].content {
                    layer.content = .counter(center: center, number: number)
                } else {
                    layer.content = .counter(center: center, number: document.nextCounter)
                }
            }
            if case let .text(_, origin) = layer.content, layer.width == nil {
                // Better broken into lines than cut by the edge of the picture.
                let room = canvas.maxX - origin.x - 8 * renderer.scale
                let isCut = layer.frame(renderer: renderer, canvas: canvas).width > room
                if isCut, room > renderer.textSize(for: layer.style) * 3 { layer.width = room }
            }
            if case let .loupe(loupe) = layer.content { layer.content = .loupe(loupe.placed(at: loupe.center, in: canvas)) }
            if let existing { document.layers[existing] = layer } else { document.layers.append(layer) }
            tied.removeAll { $0.layer == layer.id }
            if let to { tied.append((layer.id, from, to)) }
        }

        func resolve(_ end: Annotation.End, of layer: Layer.ID) throws -> (point: CGPoint, anchor: Layer.Anchor?) {
            switch end {
            case let .point(point): return (point, nil)
            case let .annotation(id, place):
                guard let target = document.layers.last(where: { $0.scriptName == id && $0.holdsArrows }) else {
                    let others = document.layers.filter { $0.id != layer && $0.holdsArrows }
                    throw UnknownAnnotation(id: id, known: others.map(\.scriptName))
                }
                let frame = target.frame(renderer: renderer, canvas: canvas)
                return (CGPoint(x: frame.midX, y: frame.midY), Layer.Anchor(layer: target.id, place: place))
            }
        }
        // What was deleted later in the same list is not there to be tied.
        tied.removeAll { item in !document.layers.contains { $0.id == item.layer } }
        for item in tied {
            guard let index = document.layers.firstIndex(where: { $0.id == item.layer }) else { continue }
            let to = try resolve(item.to, of: item.layer)
            let from = try item.from.map { try resolve($0, of: item.layer) }
            document.layers[index] = document.layers[index].movingEnds(from: from?.point ?? to.point, to: to.point)
            document.layers[index].start = from?.anchor
            document.layers[index].end = to.anchor
        }
        document.followAnchors(renderer: renderer, canvas: canvas)
        let unplaced = tied.filter { $0.from == nil }.map(\.layer)
        if !unplaced.isEmpty { document.place(unplaced, over: PixelBuffer(image), renderer: renderer, canvas: canvas) }
        self = document
    }

    /// Finds a tail for the arrows that came with only a tip and a note.
    private mutating func place(_ ids: [Layer.ID], over pixels: PixelBuffer?, renderer: ShotRenderer, canvas: CGRect) {
        var waiting = Set(ids)
        for id in ids {
            guard let index = layers.firstIndex(where: { $0.id == id }), let ends = layers[index].ends,
                  let size = renderer.noteSize(for: layers[index], canvas: canvas) else { continue }
            let target = layers[index].end.flatMap { anchor in layers.first { $0.id == anchor.layer } }
            let settled = layers.filter { !waiting.contains($0.id) }
            let taken = settled.filter { $0.ends == nil }.map { $0.frame(renderer: renderer, canvas: canvas) }
                + renderer.noteFrames(of: settled, ruler: ruler, canvas: canvas).values
                + renderer.readouts(of: settled, ruler: ruler, canvas: canvas).map(\.frame)
            let area = target.map { $0.frame(renderer: renderer, canvas: canvas) } ?? CGRect(origin: ends.to, size: .zero)
            let tail = renderer.tail(
                pointingAt: area, noteSize: size,
                avoiding: taken.filter { !$0.contains(area) }, crossing: settled.compactMap(\.ends), canvas: canvas, over: pixels
            )
            layers[index] = layers[index].movingEnds(from: tail, to: ends.to)
            waiting.remove(id)
            followAnchors(renderer: renderer, canvas: canvas)
        }
    }

    /// What would be hard to read in the finished picture, in words for whoever placed it there.
    func readingProblems(renderer: ShotRenderer, canvas: CGRect) -> [String] {
        let notes = renderer.noteFrames(of: layers, ruler: ruler, canvas: canvas)
        let words = layers.compactMap { layer -> (name: String, frame: CGRect)? in
            if case .text = layer.content { return (Annotation.description(of: layer), layer.frame(renderer: renderer, canvas: canvas)) }
            return notes[layer.id].map { (Annotation.description(of: layer), $0) }
        }
        // Almost always coordinates that were read from a smaller copy of the picture, or a bigger one.
        let outside = layers.filter { layer in
            !layer.frame(renderer: renderer, canvas: canvas).insetBy(dx: -0.5, dy: -0.5).intersects(canvas)
        }
        .map { "The \(Annotation.description(of: $0)) is outside of the picture, which has \(Int(canvas.width))x\(Int(canvas.height)) pixels." }
        let cut = words.filter { $0.frame.intersects(canvas) && !canvas.contains($0.frame) }
            .map { "The words of the \($0.name) leave the picture." }
        let overlapping = words.indices.flatMap { index in
            words[(index + 1)...].filter { $0.frame.intersects(words[index].frame) }.map {
                "The words of the \(words[index].name) and the \($0.name) overlap."
            }
        }
        return outside + cut + overlapping
    }
}

private extension Layer {
    /// What a person drew goes by the start of its identifier.
    var scriptName: String { name ?? String(id.uuidString.prefix(8)).lowercased() }
}
