import PixelKit
import SwiftUI

/// The floating bar with the capture modes and the size of the current selection.
struct StageBar: View {
    let model: StageModel
    let displayID: CGDirectDisplayID

    var body: some View {
        GlassEffectContainer(spacing: Space.s) {
            HStack(spacing: Space.s) {
                HStack(spacing: 2) {
                    mode("Capture", symbol: "viewfinder", key: "Drag or click", .capture)
                    StageBarButton(title: "Screen", symbol: "display", help: "Return") { model.captureDisplay() }
                    mode("Scrolling", symbol: "arrow.up.and.down.text.horizontal", key: "S", .scroll)
                    mode("Measure", symbol: "ruler", key: "M", .measure)
                }
                .padding(Space.xs)
                .glassEffect(.regular, in: .rect(cornerRadius: Radius.card + Space.xs))

                HStack(spacing: 4) {
                    size
                    Button("Close", systemImage: "xmark") { model.press(.escape) }
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                        .frame(width: 34, height: 34)
                        .contentShape(.rect)
                        .help("Close (Esc)")
                }
                .padding(.leading, Space.l)
                .padding(.trailing, Space.s)
                .frame(maxHeight: .infinity)
                .glassEffect(.regular, in: .rect(cornerRadius: Radius.card + Space.xs))
            }
            .fixedSize()
        }
        .padding(20)
    }

    private func mode(_ title: LocalizedStringKey, symbol: String, key: String, _ mode: StageModel.Mode) -> some View {
        StageBarButton(title: title, symbol: symbol, help: key, isSelected: model.mode == mode) { model.select(mode) }
    }

    @ViewBuilder private var size: some View {
        if let measured = model.measuredBounds {
            Button { model.confirm() } label: {
                Label(model.ruler.label(width: measured.width, height: measured.height), systemImage: "camera.fill")
            }
            .buttonStyle(PillButtonStyle(isProminent: true))
            .help("Capture what was measured (Return)")
        } else if model.mode == .measure {
            Text(verbatim: model.ruler.unit.rawValue).font(.readout).frame(minWidth: 40).help("U changes the unit")
        } else {
            let rect = model.highlight
            Text(verbatim: "\(rect?.width ?? 0) × \(rect?.height ?? 0)")
                .font(.readout)
                .foregroundStyle(rect == nil ? .secondary : .primary)
                .frame(minWidth: 104)
        }
    }
}

private struct StageBarButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let help: String
    var isSelected = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: Space.xs) {
                Image(systemName: symbol).font(.title2.weight(.medium)).frame(height: 22)
                Text(title).font(.subheadline.weight(.medium))
            }
            .frame(minWidth: 68)
            .padding(.vertical, Space.s)
            .foregroundStyle(isSelected ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.primary))
            .background(
                isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(isHovered ? 0.1 : 0)),
                in: .rect(cornerRadius: Radius.card)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
