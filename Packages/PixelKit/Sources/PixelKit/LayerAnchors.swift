import CoreGraphics

public extension Layer {
    /// The ends of an arrow or a line, which other layers can hold.
    var ends: (from: CGPoint, to: CGPoint)? {
        switch content {
        case let .arrow(from, to), let .line(from, to): (from, to)
        default: nil
        }
    }

    /// Whether an arrow can hold on to this layer.
    var holdsArrows: Bool {
        switch content {
        case .rectangle, .ellipse, .text, .counter, .highlight, .redaction, .spotlight, .loupe, .picture, .bounds: true
        case .arrow, .line, .freehand, .distance, .guide: false
        }
    }

    internal func movingEnds(from: CGPoint, to: CGPoint) -> Layer {
        var layer = self
        switch content {
        case .arrow: layer.content = .arrow(from: from, to: to)
        case .line: layer.content = .line(from: from, to: to)
        default: break
        }
        return layer
    }
}

public extension ShotDocument {
    /// Brings the ends of arrows and lines back to what they are attached to. Call it after any layer changes.
    /// An arrow whose layer is gone stays where it was.
    mutating func followAnchors(renderer: ShotRenderer, canvas: CGRect) {
        guard layers.contains(where: { $0.start != nil || $0.end != nil }) else { return }
        let targets = Dictionary(layers.map { ($0.id, $0) }) { first, _ in first }
        for index in layers.indices {
            var layer = layers[index]
            guard let ends = layer.ends else { continue }
            layer.start = layer.start.flatMap { targets[$0.layer] == nil ? nil : $0 }
            layer.end = layer.end.flatMap { targets[$0.layer] == nil ? nil : $0 }

            /// The outline of what holds an end, with some air before the arrow.
            func hold(_ anchor: Layer.Anchor?) -> (frame: CGRect, isRound: Bool, place: CGPoint?)? {
                guard let anchor, let target = targets[anchor.layer] else { return nil }
                let frame = target.frame(renderer: renderer, canvas: canvas)
                let isRound = switch target.content {
                case .ellipse, .counter: true
                default: false
                }
                let air = (4 + (layer.style.lineWidth + target.style.lineWidth) / 2) * renderer.scale
                return (anchor.place == nil ? frame.insetBy(dx: -air, dy: -air) : frame, isRound, anchor.place)
            }
            let start = hold(layer.start)
            let end = hold(layer.end)
            func aim(_ hold: (frame: CGRect, isRound: Bool, place: CGPoint?)?, else point: CGPoint) -> CGPoint {
                guard let hold else { return point }
                let place = hold.place ?? CGPoint(x: 0.5, y: 0.5)
                return CGPoint(x: hold.frame.minX + hold.frame.width * place.x, y: hold.frame.minY + hold.frame.height * place.y)
            }
            let from = aim(start, else: ends.from)
            let to = aim(end, else: ends.to)
            // What bends leaves in the direction of its bend, and not of its other end.
            let ahead = Bow(from: from, to: to, bend: layer.bend ?? 0).ahead
            let isBent = layer.bend != nil
            layers[index] = layer.movingEnds(
                from: start.map { $0.place == nil ? $0.frame.edge(towards: isBent ? ahead : to, isRound: $0.isRound) : from } ?? from,
                to: end.map { $0.place == nil ? $0.frame.edge(towards: isBent ? ahead : from, isRound: $0.isRound) : to } ?? to
            )
        }
    }
}

extension CGRect {
    /// Where a line from the middle to `point` leaves the rectangle or the ellipse inside it. A point that is
    /// already inside gives the middle back.
    func edge(towards point: CGPoint, isRound: Bool = false) -> CGPoint {
        let dx = point.x - midX
        let dy = point.y - midY
        guard width > 0, height > 0, dx != 0 || dy != 0 else { return CGPoint(x: midX, y: midY) }
        let reach = isRound
            ? 1 / hypot(dx / (width / 2), dy / (height / 2))
            : min(dx == 0 ? .infinity : width / 2 / abs(dx), dy == 0 ? .infinity : height / 2 / abs(dy))
        guard reach < 1 else { return CGPoint(x: midX, y: midY) }
        return CGPoint(x: midX + dx * reach, y: midY + dy * reach)
    }
}
