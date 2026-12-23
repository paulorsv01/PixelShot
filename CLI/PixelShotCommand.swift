import ArgumentParser
import CoreGraphics
import Foundation
import PixelKit

@main
struct PixelShotCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pixelshot",
        abstract: "Capture, measure, compare and annotate screenshots.",
        discussion: """
        Examples:
          pixelshot capture window --app com.apple.Safari --output shot.png
          pixelshot image measure --input shot.png --around 20,40,300,120 --json
          pixelshot image compare --input before.png --with after.png --output diff.png
          pixelshot show --input shot.png --annotations notes.json
          pixelshot history list --limit 5 --json

        Data goes to stdout and messages go to stderr.
        Coordinates are image pixels from the top-left corner.
        A file named "-" means stdin or stdout.
        An --output that ends in .jpg, .heic or .avif is written in that format.

        Exit codes:
          0   success
          1   failure
          2   the compared images differ
          3   the user refused the capture, or closed what was shown
          64  invalid arguments

        Issues: https://github.com/paulorsv01/PixelShot/issues
        """,
        version: Host.version,
        subcommands: [CaptureCommand.self, ShowCommand.self, ImageCommand.self, HistoryCommand.self, WindowCommand.self, ToolCommand.self]
    )
}

struct OutputOptions: ParsableArguments {
    @Flag(help: "Print the result as JSON.") var json = false
}

enum Exit {
    static let differs = ExitCode(2)
    static let refused = ExitCode(3)
}

/// A failure with the way out of it.
struct Failure: LocalizedError {
    let errorDescription: String?

    init(_ message: String) { errorDescription = message }
}

enum Console {
    static func message(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

    static func json(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try print(String(decoding: encoder.encode(value), as: UTF8.self))
    }

    static func read(_ path: String) throws -> Data {
        if path == "-" { return try FileHandle.standardInput.readToEnd() ?? Data() }
        guard FileManager.default.fileExists(atPath: path) else { throw Failure("No such file: \(path)") }
        return try Data(contentsOf: URL(filePath: path))
    }

    /// In the format that the name of the file asks for.
    static func write(_ image: CGImage, scale: CGFloat, to path: String) throws {
        try write(ImageFile.data(image, scale: scale, format: PictureFormat(pathExtension: URL(filePath: path).pathExtension) ?? .png), to: path)
    }

    static func write(_ data: Data, to path: String) throws {
        if path == "-" {
            guard isatty(STDOUT_FILENO) == 0 else {
                throw Failure("Not printing a file to the terminal. Pass a file with --output, or pipe the result.")
            }
            try FileHandle.standardOutput.write(contentsOf: data)
        } else {
            try data.write(to: URL(filePath: path), options: .atomic)
        }
    }
}
