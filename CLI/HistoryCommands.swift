import ArgumentParser
import Foundation
import PixelKit

struct HistoryCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "history",
        abstract: "List, export and delete past captures.",
        subcommands: [List.self, Annotations.self, Export.self, Delete.self]
    )

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List captures, newest first.",
            discussion: """
            Examples:
              pixelshot history list --limit 5 --json
              pixelshot history list --query "invoice safari"

            A capture matches when every word is in its name, its window, its app or
            what is written on it. The app reads new captures while it is open,
            unless that is turned off in its settings.
            """
        )
        @Option(help: "Only captures with these words in the name, window, app or picture.") var query = ""
        @Option(help: "How many to list.") var limit = 20
        @OptionGroup var format: OutputOptions

        func validate() throws {
            guard limit > 0 else { throw ValidationError("--limit must be at least 1.") }
        }

        func run() throws {
            let store = Host.store
            let records = store.records().lazy.filter { $0.matches(query) || $0.matches(query, text: store.text(of: $0.id)?.string) }.prefix(limit)
            if format.json { return try Console.json(records.map { ShotSummary($0) } as [ShotSummary]) }
            if records.isEmpty { return Console.message("Nothing in the history.") }
            for record in records {
                let date = record.createdAt.formatted(.iso8601)
                print([record.id.uuidString, date, "\(record.pixelWidth)x\(record.pixelHeight)", record.title].joined(separator: "\t"))
            }
        }
    }

    struct Annotations: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Print what was drawn on a capture, by a person or a command.",
            discussion: """
            Example:
              pixelshot history annotations --id 5C2F…

            The list has the format that show and image annotate take. Every
            annotation has an id, so sending one back with the same id changes it.
            """
        )
        @Option(help: "Capture identifier, from: pixelshot history list") var id: UUID

        func run() throws { try Console.json(Host.record(id).document.annotations) }
    }

    struct Export: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Write a capture to a file, with its annotations or without what was trimmed.",
            discussion: "Example:\n  pixelshot history export --id 5C2F… --output shot.png"
        )
        @Option(help: "Capture identifier, from: pixelshot history list") var id: UUID
        @Option(name: [.short, .long], help: "Where to write the image, or the MP4 of a recording. Use - for stdout.") var output: String

        func run() throws {
            let record = try Host.record(id)
            if record.isRecording {
                try Console.write(Data(contentsOf: Host.store.movieURL(record), options: .mappedIfSafe), to: output)
            } else {
                try Console.write(Host.store.render(record), scale: record.scale, to: output)
            }
            if output != "-" { print("path: \(output)") }
        }
    }

    struct Delete: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Delete a capture for good.",
            discussion: "Example:\n  pixelshot history delete --id 5C2F… --yes"
        )
        @Option(help: "Capture identifier, from: pixelshot history list") var id: UUID
        @Flag(name: [.customShort("n"), .long], help: "Show what would be deleted.") var dryRun = false
        @Flag(help: "Don't ask for confirmation.") var yes = false

        func run() throws {
            let record = try Host.record(id)
            let description = "\(record.title), \(record.pixelWidth)x\(record.pixelHeight), \(record.createdAt.formatted())"
            if dryRun { return print("Would delete: \(description)") }
            if !yes {
                guard isatty(STDIN_FILENO) == 1 else { throw Failure("Pass --yes to delete without a terminal to confirm in.") }
                FileHandle.standardError.write(Data("Delete \(description)? [y/N] ".utf8))
                guard readLine()?.lowercased() == "y" else { return Console.message("Kept.") }
            }
            try Host.store.delete(id)
            print("Deleted: \(description)")
        }
    }
}

extension UUID: @retroactive ExpressibleByArgument {
    public init?(argument: String) { self.init(uuidString: argument) }
}
