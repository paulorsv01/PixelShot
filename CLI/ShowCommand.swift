import ArgumentParser
import Foundation
import PixelKit

struct ShowCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "show",
        abstract: "Open a picture in the editor with annotations on it, for a person to see.",
        discussion: """
        Examples:
          echo '[{"id": "save", "type": "rectangle", "rect": [60, 20, 90, 30]},
                 {"type": "arrow", "to": "save", "label": "Cut off"}]' |
            pixelshot show --input shot.png --annotations -
          pixelshot show --capture 5C2F… --annotations more.json --output seen.png
          pixelshot show --input shot.png --wait --json

        The picture goes to the history, and the person can change everything on
        it. When its editor is already open, the annotations appear there, so
        the same command with --capture goes on with the conversation.

        With --wait, the command ends when the person presses Done, and --json
        prints what is on the picture by then, what they drew included.

        The format of the annotations is in: pixelshot image annotate --help
        """
    )
    @Option(name: [.short, .long], help: "Image file. Use - for stdin.") var input: String?
    @Option(help: "Capture identifier, from: pixelshot history list, or a previous show") var capture: UUID?
    @Option(help: "JSON file with the annotations. Use - for stdin.") var annotations: String?
    @Option(help: "Name in the history. Defaults to the one of the file.") var title: String?
    @Option(help: "Pixels per point, for the size of lines and labels. Defaults to what the file says, which is 1 for most phone screenshots.")
    var scale: Double?
    @Flag(help: "Wait until the person presses Done. Exit code 3 means they closed the window instead.") var wait = false
    @OptionGroup var result: CaptureResult

    private struct Shown: Encodable {
        let id: UUID
        let path: String?
        let annotations: [Annotation]
    }

    func validate() throws {
        guard (input == nil) != (capture == nil) else { throw ValidationError("Pass either --input or --capture.") }
        if input == "-", annotations == "-" { throw ValidationError("Only one of --input and --annotations can be stdin.") }
        if capture != nil, title != nil || scale != nil { throw ValidationError("--title and --scale go with --input.") }
        try Annotations.validate(scale: scale)
    }

    func run() async throws {
        let list = try annotations.map(Annotations.read) ?? []
        let record = try capture.map(Host.record) ?? addToHistory(checking: list)
        let document: ShotDocument
        do {
            document = try await Host.show(record.id, annotations: list, waits: wait)
        } catch where capture == nil && !(error is ExitCode) {
            // Nobody saw it, so it would only be in the way.
            try? Host.store.delete(record.id)
            throw error
        }
        if let output = result.output {
            var seen = record
            seen.document = document
            try Console.write(ImageFile.png(Host.store.render(seen), scale: seen.scale), to: output)
            if output == "-" { return }
        }
        if result.format.json {
            try Console.json(Shown(id: record.id, path: result.output, annotations: document.annotations))
        } else {
            print("id: \(record.id.uuidString)")
            if let output = result.output { print("path: \(output)") }
        }
    }

    /// Finds out what is wrong with the annotations before anything is stored or opened.
    private func addToHistory(checking list: [Annotation]) throws -> ShotRecord {
        let path = input ?? "-"
        let image = try Image(path)
        let name = path == "-" ? nil : URL(filePath: path).deletingPathExtension().lastPathComponent
        let record = ShotRecord(
            createdAt: .now, kind: .imported, name: title ?? name, pixelWidth: image.image.width, pixelHeight: image.image.height,
            scale: scale.map { CGFloat($0) } ?? image.scale
        )
        var document = ShotDocument()
        try document.apply(list, to: image.image, renderer: record.renderer)
        do {
            try Host.store.add(record, image: image.image)
        } catch let error as CocoaError where error.code == .fileWriteNoPermission {
            // The history belongs to this user, so only a sandbox keeps the command from it.
            throw Host.sandboxed
        }
        return record
    }
}
