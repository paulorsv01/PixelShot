import SwiftUI

/// What can be set before a capture, over the bar. It isn't a menu because the stage covers those.
struct StageOptions: View {
    @Bindable var preferences: Preferences
    let medium: StageModel.Medium
    @State private var microphones = Microphone.connected

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            row("Timer") {
                choices(Preferences.delays, selection: $preferences.delay) { $0 == 0 ? Text("None") : Text("\($0) s") }
            }
            if medium == .video {
                video
            } else {
                // Without a timer, the pointer is busy choosing on the frozen picture.
                row("Show pointer") { toggle("Show pointer", $preferences.showsPointer) }
                    .disabled(preferences.delay == 0)
                    .opacity(preferences.delay == 0 ? 0.4 : 1)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .font(.itemTitle)
        .padding(Space.l)
        .frame(width: 340)
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.panel))
        // The stage may cover several displays, and only one of them has the keyboard.
        .environment(\.appearsActive, true)
    }

    @ViewBuilder private var video: some View {
        row("Frames per second") {
            choices(RecordingOptions.frameRates, selection: $preferences.recording.framesPerSecond) { Text(verbatim: "\($0)") }
        }
        Divider()
        row("System audio") { toggle("System audio", $preferences.recording.recordsSystemAudio) }
        VStack(alignment: .leading, spacing: 2) {
            Text("Microphone").padding(.bottom, Space.xs)
            microphone(nil, name: String(localized: "None"))
            ForEach(microphones) { microphone($0.id, name: $0.name) }
        }
        Divider()
        row("Show pointer") { toggle("Show pointer", $preferences.recording.showsPointer) }
        row("Highlight clicks") { toggle("Highlight clicks", $preferences.recording.highlightsClicks) }
    }

    private func row(_ title: LocalizedStringKey, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            control()
        }
        .frame(minHeight: 24)
    }

    private func toggle(_ title: LocalizedStringKey, _ isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn).labelsHidden()
    }

    private func choices(_ values: [Int], selection: Binding<Int>, label: @escaping (Int) -> Text) -> some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { value in
                Button { selection.wrappedValue = value } label: { label(value).monospacedDigit() }
                    .buttonStyle(PillButtonStyle(isQuiet: selection.wrappedValue != value))
                    .accessibilityAddTraits(selection.wrappedValue == value ? .isSelected : [])
            }
        }
    }

    private func microphone(_ id: String?, name: String) -> some View {
        let isSelected = preferences.recording.microphoneID == id
        return Button { preferences.recording.microphoneID = id } label: {
            HStack(spacing: Space.s) {
                Image(systemName: "checkmark").font(.callout.weight(.semibold)).opacity(isSelected ? 1 : 0)
                Text(verbatim: name).font(.body).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
