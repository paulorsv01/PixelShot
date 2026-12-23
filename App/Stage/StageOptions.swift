import SwiftUI

/// What can be set before a capture, over the bar. It isn't a menu because the stage covers those. Every row is always there, so
/// that whatever is clicked stays under the pointer.
struct StageOptions: View {
    @Bindable var preferences: Preferences
    let model: StageModel
    @State private var devices = [
        InputDevice.Kind.microphone: InputDevice.connected(.microphone), .camera: InputDevice.connected(.camera),
    ]
    /// Which list of devices is open.
    @State private var listed: InputDevice.Kind?

    var body: some View {
        VStack(spacing: Space.m) {
            row("Timer", "timer") {
                Segments(values: Preferences.delays, selection: $preferences.delay) { $0 == 0 ? Text("None") : Text("\($0) s") }
            }
            shape
                .disabled(model.mode != .area)
                .opacity(model.mode == .area ? 1 : 0.4)
            if model.medium == .video {
                row("Frames per second", "film") {
                    Segments(values: RecordingOptions.frameRates, selection: $preferences.recording.framesPerSecond) {
                        Text(verbatim: "\($0)")
                    }
                }
                Divider()
                toggle("System audio", "speaker.wave.2", $preferences.recording.recordsSystemAudio)
                device("Microphone", "microphone", .microphone)
                device("Camera", "web.camera", .camera)
                Divider()
                toggle("Pointer", "cursorarrow", $preferences.recording.showsPointer)
                toggle("Highlight clicks", "cursorarrow.click", $preferences.recording.highlightsClicks)
                row("Keys", "keyboard") {
                    Segments(values: [nil, .shortcuts, .all], selection: $preferences.recording.shownKeys.asking(for: .keys, with: model.ask)) { Text($0?.shortTitle ?? "Off") }
                }
            } else {
                // Without a timer, the pointer is busy choosing on the frozen picture.
                toggle("Pointer", "cursorarrow", $preferences.showsPointer)
                    .disabled(preferences.delay == 0)
                    .opacity(preferences.delay == 0 ? 0.4 : 1)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(Space.l)
        .frame(width: 356)
        .overlayPreferenceValue(ListPlace.self) { place in
            if let listed, let place { list(of: listed, over: place) }
        }
        // While the panel grows, the rows are already where they end up, over the bar.
        .clipShape(.rect(cornerRadius: GlassBar.height / 2))
        .glassEffect(.regular, in: .rect(cornerRadius: GlassBar.height / 2))
        .onChange(of: preferences.areaShape) { model.reshapeSelection() }
        .animation(.snappy(duration: 0.2), value: preferences.recording)
        .animation(.snappy(duration: 0.2), value: listed)
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: symbol).foregroundStyle(.primary.opacity(0.7)).frame(width: 20)
            Text(title).font(.itemTitle)
            Spacer()
            control()
        }
        .frame(minHeight: 28)
    }

    private func toggle(_ title: LocalizedStringKey, _ symbol: String, _ isOn: Binding<Bool>) -> some View {
        row(title, symbol) { Toggle(title, isOn: isOn).labelsHidden().tint(Color.accent).pointerOnly() }
    }

    // MARK: - Shape

    /// Over two lines, since a row has no room for all of them.
    @ViewBuilder private var shape: some View {
        row("Shape", "aspectratio") {
            if preferences.areaShape.kind == .size {
                HStack(spacing: Space.xs) {
                    length("Width", $preferences.areaShape.width)
                    Text(verbatim: "×").foregroundStyle(.primary.opacity(0.7))
                    length("Height", $preferences.areaShape.height)
                    Text(verbatim: "px").foregroundStyle(.primary.opacity(0.7))
                }
                .font(.body)
                .fixedSize()
            }
        }
        HStack {
            Spacer()
            Segments(values: AreaShape.Kind.allCases, selection: $preferences.areaShape.kind) { $0.title }
        }
        .padding(.top, -Space.s)
    }

    private func length(_ title: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        TextField(title, value: value, format: .number.grouping(.never))
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 58)
            .onSubmit { model.isShowingOptions = false }
            .onExitCommand { model.press(.escape) }
    }

    // MARK: - Microphone and camera

    private func selection(_ kind: InputDevice.Kind) -> Binding<String?> {
        kind == .microphone ? $preferences.recording.microphoneID : $preferences.recording.cameraID
    }

    /// The name is only there when there is something to choose.
    private func device(_ title: LocalizedStringKey, _ symbol: String, _ kind: InputDevice.Kind) -> some View {
        let devices = devices[kind] ?? [], selection = selection(kind).asking(for: kind == .microphone ? .microphone : .camera, with: model.ask)
        return row(title, symbol) {
            if devices.count > 1, let chosen = devices.first(where: { $0.id == selection.wrappedValue }) {
                Button { listed = kind } label: {
                    HStack(spacing: Space.xs) {
                        Text(verbatim: chosen.name).lineLimit(1).truncationMode(.tail)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).imageScale(.small)
                    }
                    .foregroundStyle(.primary.opacity(0.7))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .pointerOnly()
                .anchorPreference(key: ListPlace.self, value: .bounds) { listed == kind ? $0 : nil }
            }
            Toggle(title, isOn: .init(get: { selection.wrappedValue != nil }, set: {
                selection.wrappedValue = $0 ? InputDevice.standard(kind)?.id : nil
            }))
            .labelsHidden()
            .tint(Color.accent)
            .pointerOnly()
        }
        .disabled(devices.isEmpty)
    }

    /// Over the other rows, with the chosen one where its name was. A click anywhere else closes it.
    private func list(of kind: InputDevice.Kind, over place: Anchor<CGRect>) -> some View {
        let devices = devices[kind] ?? [], selection = selection(kind)
        let chosen = devices.firstIndex { $0.id == selection.wrappedValue } ?? 0
        return GeometryReader { panel in
            let name = panel[place], height = 28.0, whole = height * Double(devices.count) + Space.xs * 2
            Color.clear.contentShape(.rect).onTapGesture { listed = nil }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(devices) { device in
                        DeviceRow(name: device.name, isSelected: device.id == selection.wrappedValue) {
                            selection.wrappedValue = device.id
                            listed = nil
                        }
                        .frame(height: height)
                    }
                }
                .padding(Space.xs)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: 232, height: min(whole, panel.size.height - Space.l * 2))
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15)) }
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .offset(
                x: name.maxX - 232 + Space.s,
                y: min(max(name.midY - Space.xs - height * (Double(chosen) + 0.5), Space.l), max(panel.size.height - Space.l - whole, Space.l))
            )
        }
        .transition(.opacity)
    }

    private struct ListPlace: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
    }
}

private struct DeviceRow: View {
    let name: String
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: Space.s) {
                Image(systemName: "checkmark").font(.callout.weight(.semibold)).opacity(isSelected ? 1 : 0)
                Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s)
            .frame(maxHeight: .infinity)
            .background(.primary.opacity(isHovered ? 0.1 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerOnly()
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension AreaShape.Kind {
    var title: Text {
        switch self {
        case .free: Text("Free")
        case .size: Text("Size")
        case .wide, .square, .tall: Text(verbatim: name)
        }
    }

    var name: String {
        switch self {
        case .free, .size: ""
        case .wide: "16:9"
        case .square: "1:1"
        case .tall: "9:16"
        }
    }
}

extension ShownKeys {
    var title: LocalizedStringKey {
        switch self {
        case .shortcuts: "Shortcuts"
        case .all: "Everything typed"
        }
    }

    /// Next to the word that says what it is about.
    var shortTitle: LocalizedStringKey {
        switch self {
        case .shortcuts: "Shortcuts"
        case .all: "Everything"
        }
    }
}
