import CoreGraphics

/// The colour of the app and of what is measured with it. Each one is bright enough for dark text on top, and has a deeper
/// shade for lines over light content, where a thin bright one is lost.
public enum Accent: String, Codable, CaseIterable, Hashable, Sendable {
    case yellow, orange, pink, purple, blue, teal, green, graphite

    public var cgColor: CGColor {
        switch self {
        case .yellow: Self.color(1.00, 0.78, 0.10)
        case .orange: Self.color(1.00, 0.60, 0.22)
        case .pink: Self.color(1.00, 0.53, 0.71)
        case .purple: Self.color(0.76, 0.62, 1.00)
        case .blue: Self.color(0.42, 0.71, 1.00)
        case .teal: Self.color(0.27, 0.84, 0.82)
        case .green: Self.color(0.44, 0.86, 0.46)
        case .graphite: Self.color(0.80, 0.81, 0.84)
        }
    }

    public var deepColor: CGColor {
        switch self {
        case .yellow: Self.color(0.80, 0.44, 0.00)
        case .orange: Self.color(0.84, 0.31, 0.00)
        case .pink: Self.color(0.83, 0.13, 0.43)
        case .purple: Self.color(0.47, 0.25, 0.87)
        case .blue: Self.color(0.00, 0.40, 0.87)
        case .teal: Self.color(0.00, 0.47, 0.50)
        case .green: Self.color(0.07, 0.50, 0.21)
        case .graphite: Self.color(0.36, 0.37, 0.41)
        }
    }

    private static func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}
