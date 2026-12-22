import CoreGraphics
import Foundation

/// A layer written by hand or by a script, such as `{"type": "arrow", "from": [10, 10], "to": [80, 40]}`.
/// The stored document has its own format, which can change without breaking anyone's scripts.
public struct Annotation: Decodable, Sendable {
    public let layer: Layer

    private enum Key: String, CodingKey, CaseIterable {
        case type, from, to, rect, at, text, number, points, axis, position, color, lineWidth, filled
    }

    private enum Kind: String, Decodable, CaseIterable {
        case arrow, line, rectangle, ellipse, text, counter, highlight, freehand, redaction, spotlight, distance, bounds, guide
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        func point(_ key: Key) throws -> CGPoint {
            let numbers = try values.decode([CGFloat].self, forKey: key)
            guard numbers.count == 2 else {
                throw DecodingError.dataCorruptedError(forKey: key, in: values, debugDescription: "Expected [x, y]")
            }
            return CGPoint(x: numbers[0], y: numbers[1])
        }
        func rect() throws -> CGRect {
            let numbers = try values.decode([CGFloat].self, forKey: .rect)
            guard numbers.count == 4, numbers[2] > 0, numbers[3] > 0 else {
                throw DecodingError.dataCorruptedError(forKey: .rect, in: values, debugDescription: "Expected [x, y, width, height]")
            }
            return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        }

        let content: Layer.Content = switch try values.decode(Kind.self, forKey: .type) {
        case .arrow: try .arrow(from: point(.from), to: point(.to))
        case .line: try .line(from: point(.from), to: point(.to))
        case .distance: try .distance(from: point(.from), to: point(.to))
        case .rectangle: try .rectangle(rect())
        case .ellipse: try .ellipse(rect())
        case .highlight: try .highlight(rect())
        case .redaction: try .redaction(rect())
        case .spotlight: try .spotlight(rect())
        case .bounds: try .bounds(PixelRect(rect().integral))
        case .text: try .text(values.decode(String.self, forKey: .text), origin: point(.at))
        case .counter: try .counter(center: point(.at), number: values.decode(Int.self, forKey: .number))
        case .freehand: try .freehand(values.decode([[CGFloat]].self, forKey: .points).map { pair in
                guard pair.count == 2 else {
                    throw DecodingError.dataCorruptedError(forKey: .points, in: values, debugDescription: "Expected [[x, y], …]")
                }
                return CGPoint(x: pair[0], y: pair[1])
            })
        case .guide: try .guide(values.decode(EdgeDetector.Axis.self, forKey: .axis), position: values.decode(Int.self, forKey: .position))
        }
        var style = Layer.Style()
        style.color = try values.decodeIfPresent(LayerColor.self, forKey: .color) ?? style.color
        style.lineWidth = try values.decodeIfPresent(CGFloat.self, forKey: .lineWidth) ?? style.lineWidth
        style.isFilled = try values.decodeIfPresent(Bool.self, forKey: .filled) ?? style.isFilled
        layer = Layer(content: content, style: style)
    }
}
