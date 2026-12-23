import ArgumentParser
import CoreGraphics
import Foundation
import PixelKit

struct CaptureCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "capture",
        abstract: "Ask PixelShot for a capture and keep it in the history.",
        discussion: """
        The screen freezes and PixelShot shows what will be captured.
        Return allows it and Esc refuses. Windows of the apps allowed in
        Settings, Command Line are captured without asking. That is also
        where "Let commands use PixelShot" has to be on.
        """,
        subcommands: [Area.self, Window.self, Display.self, Interactive.self]
    )

    struct Area: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Capture a rectangle of a display.",
            discussion: "Example:\n  pixelshot capture area --rect 0,0,800,600 --output corner.png"
        )
        @Option(help: "Pixels of the display, as x,y,width,height.") var rect: PixelRect
        @Option(help: "Display number. Defaults to the main one.") var display: UInt32?
        @OptionGroup var result: CaptureResult

        func run() async throws { try await result.finish(Host.capture(.area(rect, display: display))) }
    }

    struct Window: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Capture a window on its own, even when something covers it.",
            discussion: """
            Examples:
              pixelshot capture window --app com.apple.Safari --output shot.png
              pixelshot capture window --number 4321 --json
            """
        )
        @Option(help: "Bundle identifier of an app. Takes its frontmost window.") var app: String?
        @Option(help: "Window number, from: pixelshot window list") var number: UInt32?
        @OptionGroup var result: CaptureResult

        func validate() throws {
            guard (app == nil) != (number == nil) else {
                throw ValidationError("Pass either --app or --number. List windows with: pixelshot window list")
            }
        }

        func run() async throws { try await result.finish(Host.capture(.window(bundleIdentifier: app, number: number))) }
    }

    struct Display: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Capture a whole display.",
            discussion: "Example:\n  pixelshot capture display --output screen.png"
        )
        @Option(help: "Display number. Defaults to the main one.") var display: UInt32?
        @OptionGroup var result: CaptureResult

        func run() async throws { try await result.finish(Host.capture(.display(display))) }
    }

    struct Interactive: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Let the user choose what to capture.",
            discussion: "Example:\n  pixelshot capture interactive --output - | pbcopy"
        )
        @OptionGroup var result: CaptureResult

        func run() async throws { try await result.finish(Host.capture(.interactive)) }
    }
}

struct CaptureResult: ParsableArguments {
    @Option(name: [.short, .long], help: "Also write the image here. Use - for stdout.") var output: String?
    @OptionGroup var format: OutputOptions

    func validate() throws {
        if output == "-", format.json { throw ValidationError("--json and --output - both write to stdout. Pick one.") }
    }

    func finish(_ id: UUID) throws {
        let record = try Host.store.record(id)
        if let output { try Console.write(Host.store.render(record), scale: record.scale, to: output) }
        if output == "-" { return }
        if format.json {
            try Console.json(ShotSummary(record, path: output))
        } else {
            print("id: \(id.uuidString)")
            print("size: \(record.pixelWidth)x\(record.pixelHeight)")
            if let output { print("path: \(output)") }
        }
    }
}

struct ShotSummary: Encodable {
    let id: UUID
    let createdAt: Date
    let kind: ShotRecord.Kind
    let title: String
    let app: String?
    let isFavorite: Bool
    let width: Int
    let height: Int
    let scale: CGFloat
    /// In seconds, only for recordings.
    let duration: TimeInterval?
    let path: String?

    init(_ record: ShotRecord, path: String? = nil) {
        id = record.id
        createdAt = record.createdAt
        kind = record.kind
        title = record.title
        app = record.appName
        isFavorite = record.isFavorite
        width = record.pixelWidth
        height = record.pixelHeight
        scale = record.scale
        duration = record.playedDuration
        self.path = path
    }
}
