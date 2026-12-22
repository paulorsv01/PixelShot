import CoreGraphics
import Foundation

/// A colour as designs and style sheets write it, in sRGB. The bytes of a picture depend on the display it came from.
public struct PixelColor: Hashable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var hex: String { "#" + [red, green, blue].map { String(format: "%02X", $0) }.joined() }

    public var cgColor: CGColor { CGColor(srgbRed: components[0], green: components[1], blue: components[2], alpha: 1) }

    var components: [CGFloat] { [red, green, blue].map { CGFloat($0) / 255 } }

    /// How bright it looks, from 0 to 1, by the definition that WCAG uses.
    var luminance: Double {
        let linear = components.map { $0 <= 0.04045 ? Double($0) / 12.92 : pow((Double($0) + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}

extension PixelColor: Encodable {
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(hex)
    }
}

/// How well something reads on what is behind it, by the rules of WCAG 2.
public struct Contrast: Hashable, Sendable {
    /// What a contrast is good enough for.
    public enum Level: String, Codable, Sendable {
        /// Any text, by the strictest rule.
        case enhanced = "AAA"
        /// Any text.
        case text = "AA"
        /// Only large text, icons and the outlines of controls.
        case large = "AA large"
        case none = "fail"
    }

    public let foreground: PixelColor
    public let background: PixelColor

    public init(foreground: PixelColor, background: PixelColor) {
        self.foreground = foreground
        self.background = background
    }

    /// From 1, for the same colour, to 21, for black on white.
    public var ratio: Double {
        let (first, second) = (foreground.luminance, background.luminance)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    public var level: Level {
        switch ratio {
        case 7...: .enhanced
        case 4.5...: .text
        case 3...: .large
        default: .none
        }
    }

    /// Never rounded up to a limit that it doesn't reach.
    public var label: String {
        ((ratio * 100).rounded(.down) / 100).formatted(.number.precision(.fractionLength(0 ... 2))) + ":1"
    }
}

public extension PixelBuffer {
    /// The colour of a pixel. Nil outside the image.
    func color(at point: PixelPoint) -> PixelColor? {
        bounds.contains(point) ? color(offset: offset(point.x, point.y)) : nil
    }

    /// The most common colour of an area and the one that stands out most from it, which for text are the page and the
    /// letters. Nil when there is only one.
    func contrast(in area: PixelRect) -> Contrast? {
        guard let area = area.intersection(bounds) else { return nil }
        // Enough to see every colour that matters in a large area.
        let step = max(1, Int((Double(area.width * area.height) / 40_000).squareRoot().rounded(.up)))
        var counts: [UInt32: Int] = [:]
        for y in stride(from: area.y, to: area.maxY, by: step) {
            for x in stride(from: area.x, to: area.maxX, by: step) {
                let start = offset(x, y)
                // The corners of a window are not a colour of it.
                guard bytes[start + 3] == 255 else { continue }
                counts[UInt32(start.colorKey(in: bytes)), default: 0] += 1
            }
        }
        let total = counts.values.reduce(0, +)
        // Compression and gradients split one colour into many that nobody can tell apart.
        var groups: [UInt32: Int] = [:]
        for (key, count) in counts { groups[key & 0xF8F8F8, default: 0] += count }
        guard let group = groups.max(by: { ($0.value, $0.key) < ($1.value, $1.key) })?.key,
              let paper = counts.filter({ $0.key & 0xF8F8F8 == group }).max(by: { ($0.value, $0.key) < ($1.value, $1.key) })?.key
        else { return nil }
        let background = color(key: paper)
        // A single odd pixel is dust.
        let candidates = counts.filter { $0.value >= max(2, total / 2000) }.map { Contrast(foreground: color(key: $0.key), background: background) }
        guard let best = candidates.max(by: { ($0.ratio, $0.foreground.hex) < ($1.ratio, $1.foreground.hex) }), best.foreground != background else { return nil }
        return best
    }

    /// How well an object reads where it is. Something of a single colour, such as an icon, is compared with what is around it.
    func contrast(of object: PixelRect) -> Contrast? {
        contrast(in: object) ?? contrast(in: object.padded(by: 2))
    }

    private func color(offset: Int) -> PixelColor { color(key: UInt32(offset.colorKey(in: bytes))) }

    private func color(key: UInt32) -> PixelColor {
        let own = [key >> 16, key >> 8, key].map { CGFloat($0 & 0xFF) / 255 }
        guard let colorSpace, let sRGB = CGColorSpace(name: CGColorSpace.sRGB), colorSpace != sRGB,
              let converted = CGColor(colorSpace: colorSpace, components: own + [1])?
              .converted(to: sRGB, intent: .relativeColorimetric, options: nil)?.components, converted.count >= 3 else {
            return PixelColor(red: UInt8(key >> 16 & 0xFF), green: UInt8(key >> 8 & 0xFF), blue: UInt8(key & 0xFF))
        }
        let bytes = converted.prefix(3).map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
        return PixelColor(red: bytes[0], green: bytes[1], blue: bytes[2])
    }
}

private extension Int {
    func colorKey(in bytes: [UInt8]) -> Int { Int(bytes[self]) << 16 | Int(bytes[self + 1]) << 8 | Int(bytes[self + 2]) }
}
