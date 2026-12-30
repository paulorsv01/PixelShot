import SwiftUI

/// The bars that float over the screen: each group of controls is a capsule of glass, and what to do next has one of
/// its own.
enum GlassBar {
    static let height: CGFloat = 56
    /// Smaller over the live screen, where the app underneath is what matters.
    static let floatingHeight: CGFloat = 48
    /// Glass closer than this melts together, so it is also the distance between the groups.
    static let gap = Space.s
}

/// Choices with an icon over their name. The chosen one is marked by a lozenge that slides to it.
struct GlassChoices<Value: Hashable>: View {
    struct Choice: Identifiable {
        let value: Value
        let title: LocalizedStringKey
        let icon: Icon
        let help: LocalizedStringKey
        var id: Value { value }
    }

    enum Icon {
        case symbol(String), text(String)
        /// A tile in two halves, and how much they differ.
        case edge(Double)
    }

    static var choiceWidth: CGFloat { 64 }
    let choices: [Choice]
    let selection: Value?
    let select: (Value) -> Void
    @State private var hovered: Value?
    @Namespace private var lozenge

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices) { choice in
                let isSelected = choice.value == selection
                Button { select(choice.value) } label: {
                    VStack(spacing: 3) {
                        icon(choice.icon).frame(height: 20)
                        Text(choice.title).font(.subheadline.weight(isSelected ? .medium : .regular))
                    }
                    .foregroundStyle(.primary.opacity(isSelected ? 1 : 0.8))
                    .frame(width: Self.choiceWidth, height: GlassBar.height - Space.xs * 2)
                    .background { if isSelected { Capsule().fill(.primary.opacity(0.18)).matchedGeometryEffect(id: 0, in: lozenge) } }
                    .background { if hovered == choice.value, !isSelected { Capsule().fill(.primary.opacity(0.08)) } }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .pointerOnly()
                .onHover { hovered = $0 ? choice.value : (hovered == choice.value ? nil : hovered) }
                .help(choice.help)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(Space.xs)
        .glassEffect(.regular, in: .capsule)
    }

    @ViewBuilder private func icon(_ icon: Icon) -> some View {
        switch icon {
        case let .symbol(name): Image(systemName: name).font(.title3)
        case let .text(text): Text(verbatim: text).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 6)
        case let .edge(difference):
            let tile = RoundedRectangle(cornerRadius: 4)
            tile.strokeBorder(Color.primary, lineWidth: 1.5)
                .background(alignment: .leading) { Color.primary.opacity(difference).frame(width: 11) }
                .clipShape(tile)
                .frame(width: 22, height: 16)
                // Glass makes shapes much paler than the words next to them.
                .drawingGroup()
        }
    }
}

/// A few short choices in one line, where the system control would look disabled or take the accent colour.
struct Segments<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    var height: CGFloat = 28
    let label: (Value) -> Text
    @Namespace private var lozenge

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                let isSelected = value == selection
                Button { selection = value } label: {
                    label(value)
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.primary.opacity(isSelected ? 1 : 0.7))
                        .padding(.horizontal, Space.m)
                        .frame(height: height - 4)
                        .background { if isSelected { Capsule().fill(.primary.opacity(0.2)).matchedGeometryEffect(id: 0, in: lozenge) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .pointerOnly()
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.primary.opacity(0.08), in: .capsule)
        .animation(.snappy(duration: 0.25), value: selection)
        .fixedSize()
    }
}

/// A button on glass of its own. With a tint, it is the one thing to do next.
struct GlassButtonStyle: ButtonStyle {
    var tint: Color?
    var height = GlassBar.height
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((height > 40 ? Font.title3 : .body).weight(.semibold))
            .foregroundStyle(tint == nil ? AnyShapeStyle(.primary) : tint == .danger ? AnyShapeStyle(.white) : AnyShapeStyle(Color.ink))
            .fixedSize()
            .padding(.horizontal, (height * 0.36).rounded())
            .frame(minWidth: height, minHeight: height)
            // Glass loses its tint in a window without the keyboard, which is where most of these are.
            .background(tint ?? .clear, in: .capsule)
            .glassEffect(.regular.tint(tint).interactive(), in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// The control of something that goes on over the live screen: what is happening, and next to it the way out.
struct FloatingBar<Status: View, Action: View>: View {
    @ViewBuilder let status: Status
    @ViewBuilder let action: Action

    var body: some View {
        GlassEffectContainer(spacing: GlassBar.gap) {
            HStack(spacing: GlassBar.gap) {
                HStack(spacing: Space.s) { status }
                    .padding(.leading, Space.l)
                    .padding(.trailing, Space.s)
                    .frame(maxWidth: .infinity, minHeight: GlassBar.floatingHeight)
                    // Regular glass looks like a solid plate in a window without the keyboard. The clear one never adapts to what
                    // is under it, so the words need some of the background of their appearance.
                    .background(Color(nsColor: .windowBackgroundColor).opacity(0.4), in: .capsule)
                    .glassEffect(.clear, in: .capsule)
                action
            }
        }
    }
}

extension View {
    /// Keeps a control out of the Tab order. The bars get their keys from the view under them, and SwiftUI never stops
    /// looking for the next control to focus when some of them are swapped while the window is showing.
    func pointerOnly() -> some View { focusable(false) }

    /// Comes up from the edge of the screen the first time it is shown.
    func risesIn() -> some View { modifier(RisesIn()) }
}

private struct RisesIn: ViewModifier {
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(y: isShown || reduceMotion ? 0 : 20)
            .opacity(isShown ? 1 : 0)
            .onAppear { withAnimation(.smooth(duration: 0.28)) { isShown = true } }
    }
}
