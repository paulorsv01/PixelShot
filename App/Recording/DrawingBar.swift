import PixelKit
import SwiftUI

/// What draws over the recording, next to the control that stops it. It isn't part of the video.
struct DrawingBar: View {
    static let size = CGSize(width: toolsWidth + detailsWidth + changesWidth + GlassBar.floatingHeight + GlassBar.gap * 3, height: GlassBar.floatingHeight)
    /// The ones that stand out over most apps, few enough to choose from while talking.
    private static let colors: [LayerColor] = [.red, .yellow, .green, .blue, .white]
    private static let toolsWidth = BarToolStyle.width * CGFloat(ScreenDrawing.tools.count) + Space.xs * 2
    private static let detailsWidth = colorWidth * CGFloat(colors.count) + Space.s * 2
    private static let changesWidth = BarToolStyle.width * 2 + Space.xs * 2
    private static let colorWidth: CGFloat = 26

    let drawing: ScreenDrawing
    private var editor: EditorModel { drawing.editor }

    var body: some View {
        GlassEffectContainer(spacing: GlassBar.gap) {
            HStack(spacing: GlassBar.gap) {
                group(width: Self.toolsWidth) { ForEach(ScreenDrawing.tools) { tool($0) } }
                // Each tool has something else to choose, always in the same place.
                group(width: Self.detailsWidth) { if editor.tool == .measure { units } else { ForEach(Self.colors, id: \.self) { color($0) } } }
                group(width: Self.changesWidth) {
                    Button("Undo", systemImage: "arrow.uturn.backward", action: editor.undo).disabled(!editor.canUndo).help("Undo (⌘Z)")
                    Button("Clear", systemImage: "eraser", action: editor.removeAll).disabled(editor.document.layers.isEmpty).help("Clear everything (⌘⌫)")
                }
                .buttonStyle(BarToolStyle())
                Button("Done", systemImage: "checkmark", action: drawing.toggle)
                    .labelStyle(.iconOnly)
                    .buttonStyle(GlassButtonStyle(height: GlassBar.floatingHeight))
                    .pointerOnly()
                    .help("Back to the app. What was drawn stays (Esc)")
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .risesIn()
    }

    private func group(width: CGFloat, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 0, content: content)
            .labelStyle(.iconOnly)
            .pointerOnly()
            .frame(width: width, height: GlassBar.floatingHeight)
            .glassEffect(.regular, in: .capsule)
    }

    private func tool(_ tool: EditorModel.Tool) -> some View {
        Button { drawing.choose(tool) } label: { Label { Text(tool.title) } icon: { Image(systemName: tool.symbol) } }
            .buttonStyle(BarToolStyle(isSelected: editor.tool == tool))
            .pointerOnly()
            .help(Text("\(Text(tool.title)) (\(String(tool.key).uppercased()))"))
            .accessibilityAddTraits(editor.tool == tool ? .isSelected : [])
    }

    private var units: some View {
        Segments(values: editor.rulers, selection: .init(get: { editor.document.ruler }, set: editor.setRuler)) { Text(verbatim: $0.unit.rawValue) }
            .help("The unit of what is measured (U)")
    }

    private func color(_ color: LayerColor) -> some View {
        Button { editor.setStyle { $0.color = color } } label: {
            Circle()
                .fill(Color(cgColor: color.cgColor))
                .strokeBorder(.primary.opacity(0.25))
                .frame(width: 14, height: 14)
                .padding(4)
                .overlay { if editor.style.color == color { Circle().strokeBorder(.primary, lineWidth: 1.5) } }
                .frame(width: Self.colorWidth, height: GlassBar.floatingHeight - Space.xs * 2)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerOnly()
        .accessibilityLabel(Text(color.title))
        .accessibilityAddTraits(editor.style.color == color ? .isSelected : [])
    }
}

/// An icon in a floating bar, with a lozenge behind the chosen one.
private struct BarToolStyle: ButtonStyle {
    static let width: CGFloat = 38
    var isSelected = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.medium))
            .foregroundStyle(.primary.opacity(isSelected ? 1 : 0.8))
            .frame(width: Self.width, height: GlassBar.floatingHeight - Space.xs * 2)
            .background(.primary.opacity(isSelected ? 0.18 : configuration.isPressed ? 0.14 : isHovered ? 0.08 : 0), in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.35)
            .onHover { isHovered = $0 }
    }
}
