import PixelKit
import SwiftUI

/// What is around a picture or a movie, in the sidebar of its editor. The rows are the fills, so the list selects one.
struct BackdropSection: View {
    typealias Change = (inout Backdrop) -> Void
    let backdrop: Backdrop
    let fills: [Backdrop.Fill]
    let wallpaper: CGImage?
    let set: (Change) -> Void
    /// While a slider moves, until `commit`.
    let preview: (Change) -> Void
    let commit: () -> Void

    var body: some View {
        Section("Backdrop") {
            ForEach(fills, id: \.self) { fill in
                Label { Text(fill.title) } icon: { BackdropSwatch(fill: fill, wallpaper: wallpaper) }
            }
            if backdrop.fill != .none {
                SliderRow(
                    title: "Padding", value: Text(backdrop.padding, format: .percent.precision(.fractionLength(0))), range: 0 ... 0.25,
                    position: .init(get: { backdrop.padding }, set: { padding in preview { $0.padding = padding } }), commit: commit
                )
                .selectionDisabled()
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

private struct BackdropSwatch: View {
    let fill: Backdrop.Fill
    let wallpaper: CGImage?

    var body: some View {
        switch fill {
        case .wallpaper: framed(picture)
        case .blurredWallpaper: framed(picture.blur(radius: 3))
        case .windowColor: framed(Color(red: 0.8, green: 0.87, blue: 0.99))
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
        case .transparent: "Transparent"
        case .none: "No backdrop"
        }
    }
}

extension Backdrop.Ratio {
    var title: LocalizedStringResource {
        switch self {
        case .automatic: "Automatic"
        case .wide: "16:9"
        case .classic: "4:3"
        case .square: "1:1"
        case .tall: "9:16"
        }
    }
}
