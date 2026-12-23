import PixelKit
import SwiftUI

/// The few visual decisions that don't come from the system. Everything else uses native components.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

enum Radius {
    static let card: CGFloat = 12
    /// Outer corners follow the cards inside them: card radius plus the padding between the two.
    static let panel: CGFloat = card + Space.l
}

extension Accent {
    /// The one chosen in the settings. What draws reads it here, so that a change reaches everything that is open.
    static var current: Accent {
        get { ChosenAccent.shared.accent }
        set { ChosenAccent.shared.accent = newValue }
    }

    var title: LocalizedStringResource {
        switch self {
        case .yellow: "Yellow"
        case .orange: "Orange"
        case .pink: "Pink"
        case .purple: "Purple"
        case .blue: "Blue"
        case .teal: "Teal"
        case .green: "Green"
        case .graphite: "Graphite"
        }
    }
}

@Observable
private final class ChosenAccent {
    static let shared = ChosenAccent()
    var accent = Accent.yellow
}

/// The system would give what is on the accent of macOS. A tint on the whole window would also color the words of its buttons.
struct AccentToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Toggle(configuration).tint(Color.accent) }
}

/// The button that does what a window is for. Its words are always dark, because the system puts white ones on some accents.
struct MainActionStyle: PrimitiveButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.foregroundStyle(isEnabled ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.glassProminent)
        .tint(Color.accent)
    }
}

extension Color {
    /// The accent of the app. `accentColor` is the one of macOS, which differs when people chose one there.
    static var accent: Color { Color(cgColor: Accent.current.cgColor) }
    /// Goes on top of the accent, which is only ever used as a fill and never as text.
    static let ink = Color(red: 0.11, green: 0.10, blue: 0.07)
    /// What is chosen in a control that isn't the main action, so that the accent stays with the one that is.
    static let quietSelection = Color(nsColor: NSColor(name: nil) { appearance in
        NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.42 : 1, alpha: 1)
    })
    /// Behind white text on what can't be undone. On dark glass the red of the system turns pink.
    static let danger = Color(red: 0.84, green: 0.15, blue: 0.13)
}

extension Font {
    /// Sizes and distances, the numbers people came for.
    static let readout = Font.title3.weight(.semibold).monospacedDigit()
    static let itemTitle = Font.body.weight(.medium)
    static let itemDetail = Font.callout
}

/// A capsule button for panels that never take the keyboard, where system buttons look disabled.
struct PillButtonStyle: ButtonStyle {
    var isProminent = false
    /// Without a background until the pointer is over it, for choices next to each other.
    var isQuiet = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let highlight = configuration.isPressed ? 0.28 : isHovered ? 0.22 : isQuiet ? 0 : 0.16
        configuration.label
            .font(.body.weight(isProminent ? .semibold : .medium))
            .foregroundStyle(isProminent ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.primary))
            .fixedSize()
            .padding(.horizontal, Space.m)
            .frame(minHeight: 28)
            .background(
                isProminent
                    ? AnyShapeStyle(Color.accent.opacity(configuration.isPressed ? 0.8 : 1))
                    : AnyShapeStyle(.primary.opacity(highlight)),
                in: .capsule
            )
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovered = $0 }
    }
}

/// The same capsule for something that stays on.
struct PillToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .buttonStyle(PillButtonStyle(isProminent: configuration.isOn))
            .pointerOnly()
            .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// A key and what it does.
struct KeyHint: View {
    let key: String
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: key)
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 20)
                .background(.primary.opacity(0.14), in: .rect(cornerRadius: 5))
            Text(title).font(.itemDetail)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Tells a recording from a picture, over its first frame.
struct LengthBadge: View {
    let length: String

    var body: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "play.fill").imageScale(.small)
            Text(verbatim: length).monospacedDigit()
        }
        .fixedSize()
        .font(.callout.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, Space.s)
        .frame(height: 22)
        .background(.black.opacity(0.65), in: .capsule)
    }
}
