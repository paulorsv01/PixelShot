import SwiftUI

/// What can be set before a capture, over the bar. It isn't a menu because the stage covers those.
struct StageOptions: View {
    @Bindable var preferences: Preferences
    let medium: StageModel.Medium
    @State private var microphones = InputDevice.connected(.microphone)
    @State private var cameras = InputDevice.connected(.camera)

    var body: some View {
        VStack(spacing: Space.m) {
            row("Timer", "timer") {
                Segments(values: Preferences.delays, selection: $preferences.delay) { $0 == 0 ? Text("None") : Text("\($0) s") }
            }
            if medium == .video {
                row("Frames per second", "film") {
                    Segments(values: RecordingOptions.frameRates, selection: $preferences.recording.framesPerSecond) {
                        Text(verbatim: "\($0)")
                    }
                }
                Divider()
                toggle("System audio", "speaker.wave.2", $preferences.recording.recordsSystemAudio)
                device("Microphone", "microphone", of: .microphone, in: microphones, $preferences.recording.microphoneID)
                device("Camera", "web.camera", of: .camera, in: cameras, $preferences.recording.cameraID)
                Divider()
                toggle("Pointer", "cursorarrow", $preferences.recording.showsPointer)
                toggle("Highlight clicks", "cursorarrow.click", $preferences.recording.highlightsClicks)
                keys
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
        .frame(width: 340)
        // While the panel grows, the rows are already where they end up, over the bar.
        .clipShape(.rect(cornerRadius: GlassBar.height / 2))
        .glassEffect(.regular, in: .rect(cornerRadius: GlassBar.height / 2))
        .animation(.snappy(duration: 0.25), value: preferences.recording.microphoneID == nil)
        .animation(.snappy(duration: 0.25), value: preferences.recording.cameraID == nil)
        .animation(.snappy(duration: 0.25), value: preferences.recording.shownKeys == nil)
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

    // MARK: - Keys

    @ViewBuilder private var keys: some View {
        toggle("Show keys", "keyboard", .init(get: { preferences.recording.shownKeys != nil }, set: {
            preferences.recording.shownKeys = $0 ? .shortcuts : nil
        }))
        if let shown = preferences.recording.shownKeys {
            HStack {
                Spacer()
                Segments(values: ShownKeys.allCases, selection: .init(get: { shown }, set: { preferences.recording.shownKeys = $0 })) {
                    Text($0.title)
                }
            }
            .padding(.top, -Space.s)
            .transition(.opacity)
        }
    }

    // MARK: - Microphone and camera

    /// The list only shows up when there is something to choose.
    @ViewBuilder private func device(
        _ title: LocalizedStringKey, _ symbol: String, of kind: InputDevice.Kind, in devices: [InputDevice], _ selection: Binding<String?>
    ) -> some View {
        toggle(title, symbol, .init(get: { selection.wrappedValue != nil }, set: {
            selection.wrappedValue = $0 ? InputDevice.standard(kind)?.id : nil
        }))
        .disabled(devices.isEmpty)
        if selection.wrappedValue != nil, devices.count > 1 {
            VStack(spacing: 0) { ForEach(devices) { choice($0, selection) } }
                .padding(.leading, 20 + Space.m)
                .padding(.top, -Space.s)
                .transition(.opacity)
        }
    }

    private func choice(_ device: InputDevice, _ selection: Binding<String?>) -> some View {
        let isSelected = selection.wrappedValue == device.id
        return Button { selection.wrappedValue = device.id } label: {
            HStack(spacing: Space.s) {
                Text(verbatim: device.name).lineLimit(1).foregroundStyle(.primary.opacity(isSelected ? 1 : 0.7))
                Spacer(minLength: 0)
                Image(systemName: "checkmark").font(.callout.weight(.semibold)).opacity(isSelected ? 1 : 0)
            }
            .frame(minHeight: 26)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerOnly()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension ShownKeys {
    var title: LocalizedStringKey {
        switch self {
        case .shortcuts: "Shortcuts"
        case .all: "Everything typed"
        }
    }
}
