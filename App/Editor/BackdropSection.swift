import PixelKit
import SwiftUI

/// What is around a picture or a movie, in the sidebar of its editor. The rows are the fills, so the list selects one.
struct BackdropSection: View {
    typealias Change = (inout Backdrop) -> Void
    let backdrop: Backdrop
    let fills: [Backdrop.Fill]
    let wallpaper: CGImage?
    /// A window comes with its own corners.
    var roundsCorners = true
    let set: (Change) -> Void
    /// While a slider moves, until `commit`.
    let preview: (Change) -> Void
    let commit: () -> Void

    var body: some View {
        Section("Backdrop") {
            ForEach(fills, id: \.self) { fill in
                Label { Text(fill.title) } icon: { BackdropSwatch(fill: fill, gradient: backdrop.gradient, wallpaper: wallpaper) }
            }
            if backdrop.fill == .gradient { GradientPicker(gradient: .init(get: { backdrop.gradient }, set: { gradient in set { $0.gradient = gradient } })).selectionDisabled() }
            if backdrop.fill != .none {
                SliderRow(
                    title: "Padding", value: Text(backdrop.padding, format: .percent.precision(.fractionLength(0))), range: 0 ... 0.25,
                    position: .init(get: { backdrop.padding }, set: { padding in preview { $0.padding = padding } }), commit: commit
                )
                .selectionDisabled()
                if roundsCorners {
                    SliderRow(
                        title: "Corners", value: Text(verbatim: "\(Int(backdrop.cornerRadius))"), range: 0 ... 40,
                        position: .init(get: { backdrop.cornerRadius }, set: { radius in preview { $0.cornerRadius = radius.rounded() } }), commit: commit
                    )
                    .selectionDisabled()
                }
                // Without a background there is nothing to throw a shadow on.
                if backdrop.fill != .transparent {
                    SliderRow(
                        title: "Shadow", value: Text(backdrop.shadow, format: .percent.precision(.fractionLength(0))), range: 0 ... 1,
                        position: .init(get: { backdrop.shadow }, set: { shadow in preview { $0.shadow = shadow } }), commit: commit
                    )
                    .selectionDisabled()
                }
                Picker("Ratio", selection: .init(get: { backdrop.ratio }, set: { ratio in set { $0.ratio = ratio } })) {
                    ForEach(Backdrop.Ratio.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .selectionDisabled()
            }
        }
    }
}

struct SliderRow: View {
    let title: LocalizedStringKey
    let value: Text
    let range: ClosedRange<CGFloat>
    @Binding var position: CGFloat
    let commit: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                value.monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $position, in: range) { isEditing in
                if !isEditing { commit() }
            }
            .labelsHidden()
            .tint(Color.accent)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct GradientPicker: View {
    @Binding var gradient: Backdrop.Gradient

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 8) {
            ForEach(Backdrop.Gradient.allCases, id: \.self) { choice in
                Button { gradient = choice } label: {
                    Circle()
                        .fill(choice.style)
                        .strokeBorder(.primary.opacity(0.2))
                        .padding(3)
                        .overlay { if gradient == choice { Circle().strokeBorder(.primary, lineWidth: 2) } }
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help(Text(choice.title))
                .accessibilityLabel(Text(choice.title))
                .accessibilityAddTraits(gradient == choice ? .isSelected : [])
            }
        }
        .padding(.vertical, 2)
    }
}

private struct BackdropSwatch: View {
    let fill: Backdrop.Fill
    let gradient: Backdrop.Gradient
    let wallpaper: CGImage?

    var body: some View {
        switch fill {
        case .wallpaper: framed(picture)
        case .blurredWallpaper: framed(picture.blur(radius: 3))
        case .windowColor: framed(Color(red: 0.8, green: 0.87, blue: 0.99))
        case .gradient: framed(Rectangle().fill(gradient.style))
        case .transparent: framed(Image(systemName: "checkerboard.rectangle").resizable().foregroundStyle(.secondary))
        case .none: framed(Color.clear)
        }
    }

    private func framed(_ content: some View) -> some View {
        content
            .frame(width: 26, height: 18)
            .clipShape(.rect(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.2)) }
    }

    @ViewBuilder private var picture: some View {
        if let wallpaper {
            Image(decorative: wallpaper, scale: 1).resizable().aspectRatio(contentMode: .fill)
        } else {
            Image(systemName: "photo")
        }
    }
}

private extension Backdrop.Fill {
    var title: LocalizedStringResource {
        switch self {
        case .wallpaper: "Wallpaper"
        case .blurredWallpaper: "Blurred"
        case .windowColor: "Window color"
        case .gradient: "Gradient"
        case .transparent: "Transparent"
        case .none: "No backdrop"
        }
    }
}

private extension Backdrop.Gradient {
    var style: LinearGradient { LinearGradient(colors: colors.map { Color(cgColor: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing) }

    var title: LocalizedStringResource {
        switch self {
        case .dawn: "Dawn"
        case .dusk: "Dusk"
        case .sea: "Sea"
        case .forest: "Forest"
        case .sand: "Sand"
        case .rose: "Rose"
        case .stone: "Stone"
        case .night: "Night"
        }
    }
}

extension Backdrop.Ratio {
    var title: LocalizedStringResource {
        switch self {
        case .automatic: "Automatic"
        case .wide: "16:9"
        case .photo: "3:2"
        case .classic: "4:3"
        case .square: "1:1"
        case .tall: "9:16"
        }
    }
}
