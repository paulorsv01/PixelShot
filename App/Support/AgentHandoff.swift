import Foundation
import PixelKit

/// The command inside this app, which only talks to this app.
enum CommandLineTool {
    static let path = Bundle.main.bundleURL.appending(path: "Contents/Helpers/pixelshot").path(percentEncoded: false)
}

/// What to paste in a chat for an agent on this Mac to find a capture and what was drawn on it. It says how instead of
/// counting on a skill, which not every agent has.
enum AgentHandoff {
    static func message(for record: ShotRecord, tool: String = CommandLineTool.path) -> String {
        let command = tool.contains(" ") ? "'\(tool)'" : tool
        let name = "\(record.title), \(record.pixelWidth) × \(record.pixelHeight) px"
        if record.isRecording {
            return """
            \(String(localized: "Look at my PixelShot recording (\(name)). This writes it to a file:"))
            \(command) history export --id \(record.id.uuidString) --output recording.mp4
            """
        }
        let picture = """
        \(String(localized: "Look at my PixelShot capture (\(name)). This writes it to a file:"))
        \(command) history export --id \(record.id.uuidString) --output shot.png
        """
        guard !record.document.layers.isEmpty else { return picture }
        return picture + """
        \n
        \(String(localized: "What I drew and wrote on it, with the coordinates:"))
        \(command) history annotations --id \(record.id.uuidString)
        """
    }
}
