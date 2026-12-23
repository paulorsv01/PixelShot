import ArgumentParser
import Foundation
import PixelKit

struct ToolCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mcp",
        abstract: "Offer these commands as tools, to agents that have no terminal.",
        discussion: """
        Examples:
          claude mcp add pixelshot -- /Applications/PixelShot.app/Contents/Helpers/pixelshot mcp
          codex mcp add pixelshot -- /Applications/PixelShot.app/Contents/Helpers/pixelshot mcp

        It speaks the Model Context Protocol on stdin and stdout, and runs until
        stdin ends. Every command is a tool, such as image_measure, and takes
        what the command takes. Deleting captures is left out.

        A capture waits for Return on the frozen screen, like in a terminal.
        """
    )

    private static let instructions = """
    PixelShot gives exact pixels where looking at a picture only gives an impression: measure, and report the numbers it gives.
    Coordinates are pixels of the file from its top-left corner, and paths are absolute.
    A capture freezes the screen of the person until they press Return, so say first what it is for.
    When something is about a place on a picture, show it there: image_annotate has the format, show opens it for the person.
    """

    func run() async throws {
        if isatty(STDIN_FILENO) == 1 { Console.message("Waiting for an agent on stdin. See: pixelshot mcp --help") }
        let tools = try CommandTool.all(inHelp: Data(PixelShotCommand._dumpHelp().utf8), except: [["mcp"], ["history", "delete"]])
        let runner = try ToolRunner()
        defer { runner.clean() }
        let server = ToolServer(
            version: Host.version, instructions: Self.instructions, tools: tools, run: { try await runner.run($0, $1) },
            send: { try? FileHandle.standardOutput.write(contentsOf: $0) }
        )
        await server.serve(AsyncStream { lines in
            Thread.detachNewThread {
                while let line = readLine() { lines.yield(line) }
                lines.finish()
            }
        })
    }
}

/// Runs a tool as the command it is, so that both always do the same.
private nonisolated struct ToolRunner: Sendable {
    /// Pictures that nobody gave a place. They live as long as the conversation.
    private let folder = FileManager.default.temporaryDirectory.appending(path: "pixelshot-\(UUID().uuidString)", directoryHint: .isDirectory)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    func clean() { try? FileManager.default.removeItem(at: folder) }

    @concurrent func run(_ tool: CommandTool, _ arguments: [String: JSONValue]) async throws -> ToolServer.Answer {
        let call = folder.appending(path: UUID().uuidString)
        var arguments = arguments
        // An agent wants to see what it gets, and to measure it afterwards. Two pictures under a slider have no copy.
        if tool.canLeaveOutput, arguments["output"] == nil, arguments["before"] == nil {
            arguments["output"] = .string(call.appendingPathExtension("png").path(percentEncoded: false))
        }
        let (line, input) = try tool.line(for: arguments)
        let files = ["in", "out", "err"].map { call.appendingPathExtension($0) }
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        for (file, content) in zip(files, [input ?? Data(), Data(), Data()]) { try content.write(to: file) }

        let status = try await Self.execute(line, input: files[0], output: files[1], messages: files[2])
        var text = try files[1...].map { try String(decoding: Data(contentsOf: $0), as: UTF8.self) }.filter { !$0.isEmpty }
        var picture: Data?
        if let path = arguments["output"]?.string, let data = try? Data(contentsOf: URL(filePath: path)), let image = ImageFile.decode(data) {
            let factor = min(1, Self.largestSide / CGFloat(max(image.width, image.height)))
            picture = try ImageFile.data(ImageFile.scaled(image, by: factor), scale: 1, format: .jpeg, quality: 0.8)
            text.append("The file at \(path) is \(image.width)x\(image.height)." + (factor < 1 ? " What you see here is smaller." : ""))
        }
        // 2 says that two pictures differ, and 3 that somebody said no. Both are answers.
        return ToolServer.Answer(text: text, picture: picture, isMistake: ![0, 2, 3].contains(status))
    }

    /// Models see no more than this, and some agents refuse large answers.
    private static let largestSide: CGFloat = 1568

    private static func execute(_ line: [String], input: URL, output: URL, messages: URL) async throws -> Int32 {
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = line
        process.standardInput = try FileHandle(forReadingFrom: input)
        process.standardOutput = try FileHandle(forWritingTo: output)
        process.standardError = try FileHandle(forWritingTo: messages)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
