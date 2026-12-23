import AppKit
import UniformTypeIdentifiers

/// The panel of macOS for choosing where a file goes, and its format.
enum SavePanel {
    static func ask(for name: String, as types: [UTType]) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = types
        panel.showsContentTypes = types.count > 1
        panel.canCreateDirectories = true
        NSApp.activate()
        return await panel.begin() == .OK ? panel.url : nil
    }
}
