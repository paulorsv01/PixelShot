import PixelKit
import SwiftUI

/// The floating bar with the capture modes and the size of the current selection.
struct StageBar: View {
    let model: StageModel
    let displayID: CGDirectDisplayID

    var body: some View {
        VStack(spacing: Space.m) {
            if let request = model.request { notice(request) }
            bar
        }
        .padding(20)
    }

    /// Without this, a screen that freezes by itself would look like a fault.
    private func notice(_ request: StageModel.Request) -> some View {
        HStack(spacing: Space.l) {
            Label(
                request.proposal == nil ? "A command is waiting for a capture" : "A command wants to capture this",
                systemImage: "terminal"
            )
            .font(.itemTitle)
            HStack(spacing: Space.m) {
                if request.proposal != nil { KeyHint(key: "↩", title: "Allow") }
                KeyHint(key: "esc", title: "Refuse")
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .glassEffect(.regular, in: .capsule)
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Space.s) {
            HStack(spacing: Space.s) {
                HStack(spacing: 2) {
                    mode("Area", symbol: "rectangle.dashed", key: "Drag to select", .area)
                    mode("Window", symbol: "macwindow", key: "Space", .window)
                    StageBarButton(title: "Screen", symbol: "display", help: "Return") { model.captureDisplay() }
                    mode("Scrolling", symbol: "arrow.up.and.down.text.horizontal", key: "S", .scroll)
                    mode("Measure", symbol: "ruler", key: "M", .measure)
                    if model.reference != nil {
                        mode("Reference", symbol: "square.on.square.dashed", key: "⌘V", .reference)
                    }
                }
                .padding(Space.xs)
                .glassEffect(.regular, in: .rect(cornerRadius: Radius.card + Space.xs))

                HStack(spacing: 4) {
                    size
                    Button("Close", systemImage: "xmark") { model.press(.escape) }
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary.opacity(0.7))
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
    }

    private func mode(_ title: LocalizedStringKey, symbol: String, key: String, _ mode: StageModel.Mode) -> some View {
        StageBarButton(title: title, symbol: symbol, help: key, isSelected: model.mode == mode) { model.select(mode) }
    }

    @ViewBuilder private var size: some View {
        switch model.mode {
        case .measure where model.isSettingScale:
            ScaleField(model: model)
        case .measure:
            HStack(spacing: Space.m) {
                HStack(spacing: 2) {
                    unit(.px, help: "Pixels")
                    unit(.pt, help: "Points")
                    unit(.dp, help: "Android dp. Click again to change the scale")
                }
                if let measured = model.measuredBounds {
                    Button { model.confirm() } label: {
                        Label(model.ruler.label(width: measured.width, height: measured.height), systemImage: "camera.fill")
                            .monospacedDigit()
                    }
                    .buttonStyle(PillButtonStyle(isProminent: true))
                    .help("Capture what was measured (Return)")
                }
            }
        case .reference:
            if let reference = model.reference { ReferenceControls(reference: reference, model: model) }
        case .area, .window, .scroll:
            Group {
                if let rect = model.highlight {
                    Text(verbatim: "\(rect.width) × \(rect.height)").font(.readout)
                } else {
                    Text(hint).font(.itemDetail).foregroundStyle(.primary.opacity(0.7))
                }
            }
            .frame(minWidth: 128)
        }
    }

    private var hint: LocalizedStringKey {
        switch model.mode {
        case .window: "Click a window"
        case .scroll: "Drag over what scrolls"
        default: "Drag to select"
        }
    }

    private func unit(_ unit: Ruler.Unit, help: LocalizedStringKey) -> some View {
        let isSelected = model.ruler.unit == unit
        return Button { model.select(unit) } label: { Text(verbatim: unit.rawValue) }
            .buttonStyle(PillButtonStyle(isQuiet: !isSelected))
            .help(help)
            .accessibilityLabel(help)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Asks how long the last measurement is in dp.
private struct ScaleField: View {
    let model: StageModel
    @State private var length: Double?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Space.m) {
            if let pixels = model.lastLength {
                Text(verbatim: "\(pixels) px =").font(.readout)
                TextField("Length", value: $length, format: .number, prompt: Text(verbatim: "48"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 60)
                    .focused($isFocused)
                    .onSubmit(apply)
                    .onExitCommand { model.press(.escape) }
                    .onAppear { isFocused = true }
                    // Measuring again takes the keyboard away from the field.
                    .onChange(of: pixels) { isFocused = true }
                Text(verbatim: "dp").font(.readout)
                Button("Set", action: apply).buttonStyle(PillButtonStyle(isProminent: true))
            } else {
                Text("Measure something with a known size").font(.itemTitle)
            }
        }
        .environment(\.appearsActive, true)
    }

    private func apply() {
        if let length { model.setScale(length: length) }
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
                Image(systemName: symbol).font(.title3).frame(height: 20)
                Text(title).font(.subheadline)
            }
            .frame(minWidth: 62)
            .padding(.vertical, Space.s)
            .foregroundStyle(.primary.opacity(isSelected ? 1 : 0.8))
            .background(.primary.opacity(isSelected ? 0.28 : isHovered ? 0.12 : 0), in: .rect(cornerRadius: Radius.card))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ReferenceControls: View {
    let reference: StageModel.Reference
    let model: StageModel

    var body: some View {
        HStack(spacing: Space.m) {
            Slider(value: .init(get: { reference.opacity }, set: { opacity in
                model.changeReference { $0.opacity = opacity }
            }), in: 0.1 ... 1) { Text("Opacity") }
                .labelsHidden()
                .frame(width: 110)
                .disabled(reference.showsDifference)
                .help("Opacity")
            Toggle("Difference", isOn: .init(get: { reference.showsDifference }, set: { shows in
                model.changeReference { $0.showsDifference = shows }
            }))
            .toggleStyle(PillToggleStyle())
            .help("Show only what differs (D)")
            HStack(spacing: 2) {
                Button("Smaller", systemImage: "minus") { model.press(.character("-")) }
                    .disabled(reference.zoom == StageModel.Reference.zooms.first)
                    .help("Smaller (−)")
                Text(verbatim: "\(reference.zoom.formatted())×")
                    .font(.readout)
                    .frame(minWidth: 52)
                Button("Larger", systemImage: "plus") { model.press(.character("+")) }
                    .disabled(reference.zoom == StageModel.Reference.zooms.last)
                    .help("Larger (+)")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(PillButtonStyle(isQuiet: true))
            Button("Remove", systemImage: "trash") { model.removeReference() }
                .labelStyle(.iconOnly)
                .buttonStyle(PillButtonStyle(isQuiet: true))
                .help("Remove the reference (⌫)")
        }
        // The stage may cover several displays, and only one of them has the keyboard.
        .environment(\.appearsActive, true)
    }
}
