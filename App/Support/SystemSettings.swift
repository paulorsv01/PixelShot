import AppKit

/// The panes of System Settings that people are sent to.
enum SystemSettings: String {
    case screenRecording = "com.apple.preference.security?Privacy_ScreenCapture"
    case microphone = "com.apple.preference.security?Privacy_Microphone"
    case keyboardShortcuts = "com.apple.Keyboard-Settings.extension?Shortcuts"

    func open() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(rawValue)")!) }
}
