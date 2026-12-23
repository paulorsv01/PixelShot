import AppKit

/// The panes of System Settings that people are sent to.
enum SystemSettings: String {
    case screenRecording = "com.apple.preference.security?Privacy_ScreenCapture"
    case microphone = "com.apple.preference.security?Privacy_Microphone"
    case camera = "com.apple.preference.security?Privacy_Camera"
    case inputMonitoring = "com.apple.preference.security?Privacy_ListenEvent"
    /// Apple Intelligence is part of the pane of Siri.
    case appleIntelligence = "com.apple.Siri-Settings.extension"
    case keyboardShortcuts = "com.apple.Keyboard-Settings.extension?Shortcuts"

    func open() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(rawValue)")!) }
}
