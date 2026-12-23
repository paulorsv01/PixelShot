import AppKit
import PixelKit
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings(model: model) }
            Tab("Saving", systemImage: "square.and.arrow.down") { SavingSettings(preferences: model.preferences) }
            Tab("Recording", systemImage: "video") { RecordingSettings(preferences: model.preferences) }
            Tab("Thumbnail", systemImage: "rectangle.inset.bottomleft.filled") { ThumbnailSettings(preferences: model.preferences) }
            Tab("History", systemImage: "clock") { HistorySettings(model: model) }
            Tab("Shortcuts", systemImage: "command") { ShortcutSettings(model: model) }
            Tab("Command Line", systemImage: "terminal") { CommandLineSettings(model: model) }
        }
        .frame(width: 560)
        .toggleStyle(AccentToggleStyle())
        .onAppear { NSApp.activate() }
    }
}

private struct GeneralSettings: View {
    let model: AppModel

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Toggle("Copy every capture automatically", isOn: $preferences.copiesAutomatically)
            Toggle(isOn: $preferences.showsPointer) {
                Text("Show pointer in screenshots")
                Text("When capturing the screen or using the timer.")
            }
            Section {
                Toggle("Hide desktop icons and widgets", isOn: clutter(.desktopItems))
                Toggle(isOn: clutter(.notifications)) {
                    Text("Hide notifications")
                    Text("From pictures and recordings. You go on seeing them.")
                }
            }
            LabeledContent("Accent color") { AccentPicker(accent: $preferences.accent) }
            LoginToggle()
            LabeledContent("Permission, shortcuts and a first try") {
                Button("Show Introduction") { model.showIntroduction() }
            }
            if let updater = model.updater { UpdateSettings(updater: updater) }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func clutter(_ kind: ScreenClutter) -> Binding<Bool> {
        Binding { model.preferences.hiddenClutter.contains(kind) } set: { isHidden in
            if isHidden { model.preferences.hiddenClutter.insert(kind) } else { model.preferences.hiddenClutter.remove(kind) }
        }
    }
}

private struct SavingSettings: View {
    @Bindable var preferences: Preferences
    @State private var isChoosingFolder = false

    /// Shows what a name turns into.
    private static let example = ShotRecord(
        createdAt: .now, kind: .window, appName: "Safari", windowTitle: "PixelShot", pixelWidth: 1280, pixelHeight: 800, scale: 2
    )

    var body: some View {
        Form {
            Section {
                LabeledContent("Save to") {
                    HStack {
                        Text(verbatim: (preferences.exportFolder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Change…") { isChoosingFolder = true }
                    }
                }
                Toggle("Save every capture automatically", isOn: $preferences.savesAutomatically)
            }
            Section {
                HStack {
                    TextField("File name", text: $preferences.fileName.text, prompt: Text(verbatim: FileNamePattern.standard.text))
                    Menu("Add", systemImage: "plus") {
                        ForEach(FileNamePattern.Part.allCases, id: \.self) { part in
                            Button { add(part) } label: { Text(part.title) }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help("Add something known about each capture")
                }
            } footer: {
                Text(verbatim: "\(preferences.fileName.name(of: Self.example)).\(preferences.picture.format.fileExtension)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Section {
                Picker("Format", selection: $preferences.picture.format) {
                    ForEach(PictureFormat.allCases, id: \.self) { Text(verbatim: $0.rawValue.uppercased()).tag($0) }
                }
                if preferences.picture.format.isLossy {
                    LabeledContent("Quality") {
                        HStack {
                            Slider(value: $preferences.picture.quality, in: 0.3 ... 1).labelsHidden().tint(Color.accent).frame(width: 180)
                            Text(preferences.picture.quality, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit()
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
                Toggle(isOn: $preferences.picture.isReduced) {
                    Text("Half the size on Retina displays")
                    Text("As large as it looks on the screen, also when copied. The history keeps every pixel.")
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            if case let .success(folder) = result { preferences.exportFolder = folder }
        }
    }

    private func add(_ part: FileNamePattern.Part) {
        let text = preferences.fileName.text
        preferences.fileName.text = text + (text.isEmpty || text.hasSuffix(" ") ? "" : " ") + "{\(part.rawValue)}"
    }
}

private extension FileNamePattern.Part {
    var title: LocalizedStringResource {
        switch self {
        case .app: "App"
        case .window: "Window title"
        case .date: "Date"
        case .time: "Time"
        case .width: "Width"
        case .height: "Height"
        }
    }
}

/// Colours in a row, like the ones in the settings of macOS.
private struct AccentPicker: View {
    @Binding var accent: Accent

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(Accent.allCases, id: \.self) { choice in
                Button { accent = choice } label: { swatch(choice) }
                .buttonStyle(.plain)
                .help(Text(choice.title))
                .accessibilityLabel(Text(choice.title))
                .accessibilityAddTraits(choice == accent ? .isSelected : [])
            }
        }
    }

    private func swatch(_ choice: Accent) -> some View {
        Circle()
            .fill(Color(cgColor: choice.cgColor))
            .overlay { Circle().strokeBorder(.primary.opacity(0.15)) }
            .overlay { if choice == accent { Circle().fill(Color.ink).frame(width: 6, height: 6) } }
            .frame(width: 18, height: 18)
            .contentShape(.circle)
    }
}

private struct UpdateSettings: View {
    @Bindable var updater: Updater

    var body: some View {
        Section {
            Toggle(isOn: $updater.checksAutomatically) {
                Text("Check for updates automatically")
                Text("Once a day, by asking GitHub for the latest version.")
            }
            LabeledContent("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                Button(updater.title) { updater.check() }.disabled(!updater.canCheck)
            }
        }
    }
}

private struct RecordingSettings: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Picker("Frames per second", selection: $preferences.recording.framesPerSecond) {
                ForEach(RecordingOptions.frameRates, id: \.self) { Text(verbatim: "\($0)").tag($0) }
            }
            Section {
                Toggle("Record system audio", isOn: $preferences.recording.recordsSystemAudio)
                DevicePicker(title: "Microphone", kind: .microphone, selection: $preferences.recording.microphoneID.asking(for: .microphone))
            }
            Section {
                DevicePicker(title: "Camera", kind: .camera, selection: $preferences.recording.cameraID.asking(for: .camera))
                Picker("Shape", selection: $preferences.cameraLook.shape) {
                    ForEach(CameraLook.Shape.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Size", selection: $preferences.cameraLook.size) {
                    ForEach(CameraLook.Size.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle(isOn: $preferences.cameraLook.isMirrored) {
                    Text("Mirror the picture")
                    Text("Turn it off when you hold up something to read.")
                }
            }
            Section {
                Toggle("Show pointer", isOn: $preferences.recording.showsPointer)
                Toggle("Highlight clicks", isOn: $preferences.recording.highlightsClicks)
                Picker(selection: $preferences.recording.shownKeys.asking(for: .keys)) {
                    Text("Never").tag(ShownKeys?.none)
                    ForEach(ShownKeys.allCases, id: \.self) { Text($0.title).tag(ShownKeys?.some($0)) }
                } label: {
                    Text("Show keys")
                    Text("Passwords typed in password fields are never shown.")
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct DevicePicker: View {
    let title: LocalizedStringKey
    let kind: InputDevice.Kind
    @Binding var selection: String?
    @State private var devices: [InputDevice] = []

    var body: some View {
        Picker(title, selection: $selection) {
            Text("None").tag(String?.none)
            ForEach(devices) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
            if let selection, !devices.contains(where: { $0.id == selection }) {
                Text("Not connected").tag(String?.some(selection))
            }
        }
        .onAppear { devices = InputDevice.connected(kind) }
    }
}

private struct ThumbnailSettings: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Picker("Show for", selection: $preferences.thumbnailTime) {
                Text("5 seconds").tag(Preferences.ThumbnailTime.short)
                Text("10 seconds").tag(Preferences.ThumbnailTime.medium)
                Text("30 seconds").tag(Preferences.ThumbnailTime.long)
                Text("Until closed").tag(Preferences.ThumbnailTime.forever)
                Text("Don't show").tag(Preferences.ThumbnailTime.hidden)
            }
            Picker("Corner", selection: $preferences.thumbnailCorner) {
                Text("Bottom left").tag(Preferences.Corner.left)
                Text("Bottom right").tag(Preferences.Corner.right)
            }
            .disabled(preferences.thumbnailTime == .hidden)
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct HistorySettings: View {
    let model: AppModel
    @State private var usedBytes = 0
    @State private var usedRecordingBytes = 0

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Picker("Keep for", selection: $preferences.historyDays) {
                Text("7 days").tag(7)
                Text("30 days").tag(30)
                Text("90 days").tag(90)
                Text("Always").tag(0)
            }
            Toggle(isOn: $preferences.readsText) {
                Text("Find captures by what is written on them")
                Text("This Mac reads the text and keeps it next to each picture.")
            }
            limit("Screenshots", $preferences.historyGigabytes, choices: [1, 5, 10, 20], used: usedBytes)
            limit("Recordings", $preferences.recordingGigabytes, choices: [5, 20, 50, 100], used: usedRecordingBytes)
            Section {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.library.store.root]) }
            } footer: {
                Text("Favorites are never removed automatically.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: preferences.readsText) { model.readTexts() }
        .task(id: model.preferences.retention) {
            await model.library.prune(model.preferences.retention)
            let records = model.library.records
            usedBytes = model.library.store.totalBytes(of: records.filter { !$0.isRecording })
            usedRecordingBytes = model.library.store.totalBytes(of: records.filter(\.isRecording))
        }
    }

    private func limit(_ title: LocalizedStringKey, _ gigabytes: Binding<Int>, choices: [Int], used: Int) -> some View {
        Picker(selection: gigabytes) {
            ForEach(choices, id: \.self) { Text("Up to \($0) GB").tag($0) }
        } label: {
            Text(title)
            Text("\(Int64(used), format: .byteCount(style: .file)) in use")
        }
    }
}

private struct ShortcutSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            ForEach(GlobalAction.allCases, id: \.self) { action in
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent { recorder(action) } label: { Text(action.title) }
                    if let warning = warning(action) {
                        Label(warning, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                    }
                }
            }
            LabeledContent("macOS shortcuts") {
                Button("Open Keyboard Settings") { SystemSettings.keyboardShortcuts.open() }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func recorder(_ action: GlobalAction) -> some View {
        ShortcutRecorder(shortcut: model.preferences.shortcuts[action]) { isRecording in
            // While recording, the current shortcuts must reach the recorder instead of the app.
            model.hotKeys.register(isRecording ? [:] : model.preferences.shortcuts)
        } onChange: { shortcut in
            model.preferences.shortcuts[action] = shortcut
        }
        .fixedSize()
    }

    private func warning(_ action: GlobalAction) -> LocalizedStringKey? {
        guard let shortcut = model.preferences.shortcuts[action] else { return nil }
        if model.preferences.shortcuts.contains(where: { $0.key != action && $0.value == shortcut }) {
            return "Used by another action"
        }
        return shortcut.isTakenBySystem ? "macOS uses this one. Turn it off there or pick another." : nil
    }
}

private struct CommandLineSettings: View {
    let model: AppModel
    @State private var isChoosingApp = false

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section {
                Toggle(isOn: $preferences.answersCommands) {
                    Text("Let commands use PixelShot")
                    Text("For scripts and coding agents on this Mac. A capture still waits for you to allow it.")
                }
                LabeledContent("Use it in the Terminal") {
                    Button("Copy Install Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("sudo ln -sf '\(CommandLineTool.path)' /usr/local/bin/pixelshot", forType: .string)
                    }
                }
            }
            Section {
                ForEach(preferences.unattendedApps, id: \.self) { identifier in
                    HStack {
                        AppLabel(identifier: identifier)
                        Spacer()
                        Button("Remove", systemImage: "minus.circle.fill") {
                            preferences.unattendedApps.removeAll { $0 == identifier }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
                Button("Add App…") { isChoosingApp = true }
            } header: {
                Text("Capture without asking")
            } footer: {
                Text("Commands always wait for you to allow a capture, except for windows of these apps.")
                    .foregroundStyle(.secondary)
            }
            .disabled(!preferences.answersCommands)
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: preferences.answersCommands) { model.answerCommands() }
        .fileImporter(isPresented: $isChoosingApp, allowedContentTypes: [.application]) { result in
            guard case let .success(url) = result, let identifier = Bundle(url: url)?.bundleIdentifier,
                  !preferences.unattendedApps.contains(identifier) else { return }
            preferences.unattendedApps.append(identifier)
        }
    }
}

private struct AppLabel: View {
    let identifier: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
            Label {
                Text(verbatim: FileManager.default.displayName(atPath: url.path(percentEncoded: false)))
            } icon: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false))).resizable().frame(width: 20, height: 20)
            }
        } else {
            Text(verbatim: identifier)
        }
    }
}
