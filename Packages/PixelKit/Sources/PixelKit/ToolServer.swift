import Foundation

/// Speaks the Model Context Protocol, one line of JSON per message. It knows both ways in: `initialize`, which agents used until
/// 2025, and `server/discover`, where every request says its version.
public actor ToolServer {
    public struct Answer: Sendable {
        public var text: [String]
        /// A picture to look at, as a JPEG.
        public var picture: Data?
        public var isMistake: Bool

        public init(text: [String], picture: Data? = nil, isMistake: Bool = false) {
            self.text = text
            self.picture = picture
            self.isMistake = isMistake
        }
    }

    public typealias Run = @Sendable (CommandTool, [String: JSONValue]) async throws -> Answer

    private struct Refusal: Error {
        let code: Int
        let message: String
        var data: JSONValue?
    }

    private static let current = "2026-07-28"
    private static let withHandshake = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let versionKey = "io.modelcontextprotocol/protocolVersion"

    private let version: String
    private let instructions: String
    private let tools: [CommandTool]
    private let run: Run
    private let send: @Sendable (Data) -> Void
    private var calls: [JSONValue: Task<Void, Never>] = [:]

    public init(version: String, instructions: String, tools: [CommandTool], run: @escaping Run, send: @escaping @Sendable (Data) -> Void) {
        self.version = version
        self.instructions = instructions
        self.tools = tools
        self.run = run
        self.send = send
    }

    /// Ends with the messages, and takes along whatever still runs.
    public func serve(_ lines: some AsyncSequence<String, Never>) async {
        for await line in lines where !line.isEmpty { receive(line) }
        for call in calls.values { call.cancel() }
        for call in calls.values { await call.value }
    }

    private func receive(_ line: String) {
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)) else {
            return reply(to: .null, with: Refusal(code: -32700, message: "This is not JSON."))
        }
        guard let method = message["method"]?.string else {
            return reply(to: message["id"] ?? .null, with: Refusal(code: -32600, message: "A message needs a method."))
        }
        guard let id = message["id"] else {
            if method == "notifications/cancelled", let id = message["params"]?["requestId"] { calls[id]?.cancel() }
            return
        }
        let params = message["params"] ?? [:]
        guard method == "tools/call" else {
            do { return try reply(to: id, with: result(of: method, params)) } catch { return reply(to: id, with: error) }
        }
        // Waiting for somebody at the screen can take minutes, and other tools go on meanwhile.
        calls[id] = Task {
            do {
                let result = try await call(params)
                finish(id) { reply(to: id, with: result) }
            } catch {
                finish(id) { reply(to: id, with: error) }
            }
        }
    }

    /// Nobody wants the answer of a call that was cancelled.
    private func finish(_ id: JSONValue, _ answer: () -> Void) {
        calls[id] = nil
        if !Task.isCancelled { answer() }
    }

    private func result(of method: String, _ params: JSONValue) throws -> [String: JSONValue] {
        let abilities: JSONValue = ["tools": [:]]
        let server: JSONValue = ["name": "pixelshot", "title": "PixelShot", "version": .string(version)]
        // A new version of the app is a new server.
        let lifetime: [String: JSONValue] = ["ttlMs": 3_600_000, "cacheScope": "private"]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? ""
            return [
                "protocolVersion": .string(Self.withHandshake.contains(asked) ? asked : Self.withHandshake[0]),
                "capabilities": abilities, "serverInfo": server, "instructions": .string(instructions),
            ]
        case "server/discover":
            try checkVersion(params)
            return [
                "supportedVersions": .array(([Self.current] + Self.withHandshake).map { .string($0) }),
                "capabilities": abilities, "instructions": .string(instructions), "_meta": ["io.modelcontextprotocol/serverInfo": server],
            ].merging(lifetime) { $1 }
        case "tools/list":
            try checkVersion(params)
            return ["tools": .array(tools.map(\.description))].merging(lifetime) { $1 }
        case "ping":
            return [:]
        default:
            throw Refusal(code: -32601, message: "There is no \(method) here.")
        }
    }

    private func checkVersion(_ params: JSONValue) throws {
        guard let asked = params["_meta"]?[Self.versionKey]?.string else { return }
        let known = [Self.current] + Self.withHandshake
        guard !known.contains(asked) else { return }
        throw Refusal(
            code: -32022, message: "Unsupported protocol version",
            data: ["supported": .array(known.map { .string($0) }), "requested": .string(asked)]
        )
    }

    private func call(_ params: JSONValue) async throws -> [String: JSONValue] {
        try checkVersion(params)
        let name = params["name"]?.string ?? ""
        guard let tool = tools.first(where: { $0.name == name }) else { throw Refusal(code: -32602, message: "Unknown tool: \(name)") }
        let arguments: [String: JSONValue] = if case let .object(fields)? = params["arguments"] { fields } else { [:] }
        let answer: Answer
        do {
            answer = try await run(tool, arguments)
        } catch {
            // What an agent can put right by itself is an answer. Errors of the protocol often never reach it.
            answer = Answer(text: [error.localizedDescription], isMistake: true)
        }
        var content = answer.text.map { ["type": "text", "text": .string($0)] as JSONValue }
        if let picture = answer.picture {
            content.append(["type": "image", "data": .string(picture.base64EncodedString()), "mimeType": "image/jpeg"])
        }
        return ["content": .array(content), "isError": .bool(answer.isMistake)]
    }

    private func reply(to id: JSONValue, with result: [String: JSONValue]) {
        write(["jsonrpc": "2.0", "id": id, "result": .object(result.merging(["resultType": "complete"]) { $1 })])
    }

    private func reply(to id: JSONValue, with error: any Error) {
        let refusal = error as? Refusal ?? Refusal(code: -32603, message: error.localizedDescription)
        var fields: [String: JSONValue] = ["code": .integer(refusal.code), "message": .string(refusal.message)]
        fields["data"] = refusal.data
        write(["jsonrpc": "2.0", "id": id, "error": .object(fields)])
    }

    private func write(_ message: JSONValue) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        guard let data = try? encoder.encode(message) else { return }
        send(data + [UInt8(ascii: "\n")])
    }
}
