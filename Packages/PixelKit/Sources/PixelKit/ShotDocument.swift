import CoreGraphics
import Foundation

/// Everything the user added to a capture. Coordinates are image pixels from the top-left corner.
public struct ShotDocument: Codable, Hashable, Sendable {
    public var layers: [Layer]
    public var crop: PixelRect?
    public var backdrop: Backdrop
    public var ruler: Ruler

    public init(
        layers: [Layer] = [], crop: PixelRect? = nil,
        backdrop: Backdrop = Backdrop(), ruler: Ruler = .pixels
    ) {
        self.layers = layers
        self.crop = crop
        self.backdrop = backdrop
        self.ruler = ruler
    }

    /// Whether the finished image is anything else than the capture itself.
    public var changesPicture: Bool { !layers.isEmpty || crop != nil || backdrop.fill != .none }

    public var hasMeasurements: Bool { layers.contains(where: \.isMeasurement) }

    /// Whether drawing the layers takes the pixels under them.
    public var needsPixels: Bool {
        layers.contains { layer in
            switch layer.content {
            case .distance, .bounds, .guide, .loupe: true
            case .redaction: layer.style.redaction != .solid
            default: false
            }
        }
    }

    public var redactions: [CGRect] {
        layers.compactMap { if case let .redaction(rect) = $0.content { rect } else { nil } }
    }

    public var nextCounter: Int {
        1 + layers.reduce(0) { highest, layer in
            if case let .counter(_, number) = layer.content { max(highest, number) } else { highest }
        }
    }
}

/// How measured pixels are written down. Points and dp are only right when the scale is known.
public struct Ruler: Codable, Hashable, Sendable {
    public enum Unit: String, Codable, CaseIterable, Hashable, Sendable {
        case px, pt, dp
    }

    public var unit: Unit
    public var pixelsPerUnit: Double

    public init(unit: Unit, pixelsPerUnit: Double) {
        self.unit = unit
        self.pixelsPerUnit = pixelsPerUnit
    }

    public static let pixels = Ruler(unit: .px, pixelsPerUnit: 1)

    /// Calibrates from a distance whose real size is known, such as a 48 dp button.
    public init?(unit: Unit, pixels: Int, knownLength: Double) {
        guard pixels > 0, knownLength > 0 else { return nil }
        self.init(unit: unit, pixelsPerUnit: Double(pixels) / knownLength)
    }

    public func value(_ pixels: Int) -> String {
        (Double(pixels) / pixelsPerUnit).formatted(
            .number.precision(.fractionLength(0 ... 1)).grouping(.never)
        )
    }

    public func label(_ pixels: Int) -> String {
        unit == .px ? value(pixels) : "\(value(pixels)) \(unit.rawValue)"
    }

    public func label(width: Int, height: Int) -> String {
        let size = "\(value(width)) × \(value(height))"
        return unit == .px ? size : "\(size) \(unit.rawValue)"
    }
}

public struct Layer: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var content: Content
    public var style: Style
    /// What a script calls this layer.
    public var name: String?
    /// A note that belongs to the layer and stays next to it.
    public var label: String?
    /// The width of a text, which breaks into lines to fit. Without one, only its own line breaks count.
    public var width: CGFloat?
    /// What the ends of an arrow or a line are attached to.
    public var start: Anchor?
    public var end: Anchor?
    /// How much an arrow or a line curves to the left of its way, for the distance between its ends. Nil is straight.
    public var bend: CGFloat?
    /// The colour of a measurement, which keeps the one it was made with. Nil is yellow, the only one before 0.3.3.
    public var accent: Accent?

    public init(
        id: UUID = UUID(), content: Content, style: Style = Style(), label: String? = nil, width: CGFloat? = nil, accent: Accent? = nil
    ) {
        self.id = id
        self.content = content
        self.style = style
        self.label = label
        self.width = width
        self.accent = accent
    }

    public var isRedaction: Bool {
        if case .redaction = content { true } else { false }
    }

    public var isPicture: Bool {
        if case .picture = content { true } else { false }
    }

    /// How a redaction hides what is under it. Nothing of that stays in any of them.
    public enum RedactionLook: String, Codable, CaseIterable, Hashable, Sendable {
        /// Made up blocks.
        case pixelated
        case solid
        /// As if there had been nothing.
        case erased
    }

    /// Ties the end of an arrow to another layer, so it goes along when that one moves.
    public struct Anchor: Codable, Hashable, Sendable {
        public var layer: Layer.ID
        /// A place inside the layer, from 0 to 1 on each axis. Nil points at its middle and stops at its outline.
        public var place: CGPoint?

        public init(layer: Layer.ID, place: CGPoint? = nil) {
            self.layer = layer
            self.place = place
        }
    }

    public enum Content: Codable, Hashable, Sendable {
        case arrow(from: CGPoint, to: CGPoint)
        case line(from: CGPoint, to: CGPoint)
        case rectangle(CGRect)
        case ellipse(CGRect)
        case text(String, origin: CGPoint)
        case counter(center: CGPoint, number: Int)
        case highlight(CGRect)
        case freehand([CGPoint])
        case redaction(CGRect)
        case spotlight(CGRect)
        case loupe(Loupe)
        case picture(PastedPicture)
        case distance(from: CGPoint, to: CGPoint)
        case bounds(PixelRect)
        case guide(EdgeDetector.Axis, position: Int)
    }

    public struct Style: Codable, Hashable, Sendable {
        public var color: LayerColor
        public var lineWidth: CGFloat
        /// Shapes in one colour, text as a note on that colour, and a redaction as a black bar instead of a mosaic.
        public var isFilled: Bool
        public var isHandDrawn: Bool
        /// A redaction that looks like what is around it.
        public private(set) var isErased = false

        public var redaction: RedactionLook {
            get { isErased ? .erased : isFilled ? .solid : .pixelated }
            set {
                isErased = newValue == .erased
                isFilled = newValue == .solid
            }
        }

        public init(redaction: RedactionLook) {
            self.init()
            self.redaction = redaction
        }

        public init(color: LayerColor = .red, lineWidth: CGFloat = 4, isFilled: Bool = false, isHandDrawn: Bool = false) {
            self.color = color
            self.lineWidth = lineWidth
            self.isFilled = isFilled
            self.isHandDrawn = isHandDrawn
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            color = try values.decode(LayerColor.self, forKey: .color)
            lineWidth = try values.decode(CGFloat.self, forKey: .lineWidth)
            isFilled = try values.decode(Bool.self, forKey: .isFilled)
            // Captures from before 0.2 don't have it.
            isHandDrawn = try values.decodeIfPresent(Bool.self, forKey: .isHandDrawn) ?? false
            // And these from before 0.4.
            isErased = try values.decodeIfPresent(Bool.self, forKey: .isErased) ?? false
        }
    }
}

public enum LayerColor: String, Codable, CaseIterable, Hashable, Sendable {
    case red, orange, yellow, green, blue, purple, black, white

    public var components: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        switch self {
        case .red: (0.90, 0.28, 0.30)
        case .orange: (0.96, 0.52, 0.12)
        case .yellow: (1.00, 0.78, 0.10)
        case .green: (0.19, 0.64, 0.42)
        case .blue: (0.18, 0.49, 0.96)
        case .purple: (0.56, 0.31, 0.89)
        case .black: (0.11, 0.10, 0.07)
        case .white: (1, 1, 1)
        }
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: components.red, green: components.green, blue: components.blue, alpha: 1)
    }

    /// Black or white, whichever reads better on top of this colour.
    public var contrasting: LayerColor {
        let luminance = 0.299 * components.red + 0.587 * components.green + 0.114 * components.blue
        return luminance > 0.6 ? .black : .white
    }
}
