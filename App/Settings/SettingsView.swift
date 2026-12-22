import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings(preferences: model.preferences) }
            Tab("Thumbnail", systemImage: "rectangle.inset.bottomleft.filled") { ThumbnailSettings(preferences: model.preferences) }
            Tab("History", systemImage: "clock") { HistorySettings(model: model) }
            Tab("Shortcuts", systemImage: "command") { ShortcutSettings(model: model) }
            Tab("Command Line", systemImage: "terminal") { CommandLineSettings(preferences: model.preferences) }
        }
        .frame(width: 520)
        .onAppear { NSApp.activate() }
    }
}

private struct GeneralSettings: View {
    @Bindable var preferences: Preferences
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var isChoosingFolder = false

    var body: some View {
        Form {
            LabeledContent("Save screenshots to") {
                HStack {
                    Text(verbatim: (preferences.exportFolder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Change…") { isChoosingFolder = true }
                }
            }
            Toggle("Copy every capture automatically", isOn: $preferences.copiesAutomatically)
            Toggle("Open at login", isOn: $opensAtLogin)
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            if case let .success(folder) = result { preferences.exportFolder = folder }
        }
        .onChange(of: opensAtLogin) { _, isOn in
            do {
                try isOn ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            } catch {
                opensAtLogin = SMAppService.mainApp.status == .enabled
                NSApp.presentError(error)
            }
        }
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

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Picker("Keep for", selection: $preferences.historyDays) {
                Text("7 days").tag(7)
                Text("30 days").tag(30)
                Text("90 days").tag(90)
                Text("Always").tag(0)
            }
            Picker("Use at most", selection: $preferences.historyGigabytes) {
                ForEach([1, 5, 10, 20], id: \.self) { Text(verbatim: "\($0) GB").tag($0) }
            }
            LabeledContent("In use") {
                HStack {
                    Text(Int64(usedBytes), format: .byteCount(style: .file))
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.library.store.root]) }
                }
            }
            Text("Favorites are never removed automatically.").foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: model.preferences.retention) {
            await model.library.prune(model.preferences.retention)
            usedBytes = model.library.store.totalBytes(of: model.library.records)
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
                Button("Open Keyboard Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts")!)
                }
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
    @Bindable var preferences: Preferences
    @State private var isChoosingApp = false

    private static let tool = Bundle.main.bundleURL.appending(path: "Contents/Helpers/pixelshot").path(percentEncoded: false)

    var body: some View {
        Form {
            Section {
                LabeledContent("Use it in the Terminal") {
                    Button("Copy Install Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("sudo ln -sf '\(Self.tool)' /usr/local/bin/pixelshot", forType: .string)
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
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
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
