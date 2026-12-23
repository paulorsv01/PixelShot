import CoreGraphics

/// What is around a picture or a movie, and how it sits on it.
public struct Backdrop: Hashable, Sendable {
    public enum Fill: String, Codable, CaseIterable, Hashable, Sendable {
        case none, wallpaper, blurredWallpaper, windowColor, gradient, transparent
    }

    /// From the top-left corner to the one across.
    public enum Gradient: String, Codable, CaseIterable, Hashable, Sendable {
        case dawn, dusk, sea, forest, sand, rose, stone, night

        public var colors: [CGColor] {
            let colors: [UInt32] = switch self {
            case .dawn: [0xFFD9A0, 0xFFA38F, 0xC98BC9]
            case .dusk: [0x5B5BD6, 0xA15BC4, 0xF08A8A]
            case .sea: [0x9BE3E0, 0x4FA9DE, 0x3B66C4]
            case .forest: [0xCBE8B0, 0x62B58F, 0x2A6F74]
            case .sand: [0xF7EDDC, 0xE8D0B0, 0xCDA988]
            case .rose: [0xFFE0E6, 0xF9B0C3, 0xDB86B8]
            case .stone: [0xF1F2F4, 0xD3D8DF, 0xA9B2BF]
            case .night: [0x3A4152, 0x222737, 0x12141D]
            }
            return colors.map { color in
                CGColor(
                    srgbRed: CGFloat(color >> 16 & 0xFF) / 255, green: CGFloat(color >> 8 & 0xFF) / 255, blue: CGFloat(color & 0xFF) / 255, alpha: 1
                )
            }
        }
    }

    public enum Ratio: String, Codable, CaseIterable, Hashable, Sendable {
        case automatic, wide, photo, classic, square, tall

        public var value: CGFloat? {
            switch self {
            case .automatic: nil
            case .wide: 16 / 9
            case .photo: 3 / 2
            case .classic: 4 / 3
            case .square: 1
            case .tall: 9 / 16
            }
        }
    }

    public var fill: Fill
    public var gradient: Gradient
    /// Space around the capture, as a fraction of its longest side.
    public var padding: CGFloat
    public var ratio: Ratio
    /// In points of the screen.
    public var cornerRadius: CGFloat
    /// From 0 to 1.
    public var shadow: CGFloat

    public init(
        fill: Fill = .none, gradient: Gradient = .dusk, padding: CGFloat = 0.08, ratio: Ratio = .automatic, cornerRadius: CGFloat = 10,
        shadow: CGFloat = 0.5
    ) {
        self.fill = fill
        self.gradient = gradient
        self.padding = padding
        self.ratio = ratio
        self.cornerRadius = cornerRadius
        self.shadow = shadow
    }

    public var usesWallpaper: Bool { fill == .wallpaper || fill == .blurredWallpaper }
}

extension Backdrop: Codable {
    private enum CodingKeys: CodingKey {
        case fill, gradient, padding, ratio, cornerRadius, shadow
    }

    /// Captures from before 0.4 only have a fill, a padding and a ratio.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        fill = try values.decode(Fill.self, forKey: .fill)
        gradient = try values.decodeIfPresent(Gradient.self, forKey: .gradient) ?? gradient
        padding = try values.decode(CGFloat.self, forKey: .padding)
        ratio = try values.decode(Ratio.self, forKey: .ratio)
        cornerRadius = try values.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? cornerRadius
        shadow = try values.decodeIfPresent(CGFloat.self, forKey: .shadow) ?? shadow
    }
}
