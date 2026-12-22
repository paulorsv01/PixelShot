import AppKit

enum AppRelaunch {
    /// Quits and opens the app again. macOS only lets it see the screen after that.
    static func perform() {
        let opener = Process()
        opener.executableURL = URL(filePath: "/bin/sh")
        opener.arguments = [
            "-c", "while kill -0 $0 2>/dev/null; do sleep 0.1; done; open \"$1\"",
            "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath,
        ]
        do {
            try opener.run()
            NSApp.terminate(nil)
        } catch {
            NSApp.presentError(error)
        }
    }
}
