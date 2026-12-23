import Foundation
import PixelKit
import Synchronization
import Testing

private let help = Data(#"""
{"serializationVersion": 0, "command": {"commandName": "pixelshot", "subcommands": [
  {"commandName": "help", "arguments": []},
  {"commandName": "mcp", "arguments": []},
  {"commandName": "image", "subcommands": [
    {"commandName": "measure", "abstract": "Find the size.", "discussion": "Example:\n  pixelshot image measure\n\nPixels only.", "arguments": [
      {"kind": "option", "preferredName": {"kind": "long", "name": "input"}, "abstract": "Image file. Use - for stdin.",
       "isOptional": false, "isRepeating": false, "shouldDisplay": true},
      {"kind": "option", "preferredName": {"kind": "long", "name": "around"}, "isOptional": true, "isRepeating": false, "shouldDisplay": true},
      {"kind": "flag", "preferredName": {"kind": "long", "name": "smart"}, "isOptional": true, "isRepeating": false, "shouldDisplay": true},
      {"kind": "flag", "preferredName": {"kind": "long", "name": "json"}, "isOptional": true, "isRepeating": false, "shouldDisplay": true},
      {"kind": "flag", "preferredName": {"kind": "long", "name": "help"}, "isOptional": true, "isRepeating": false, "shouldDisplay": true}]},
    {"commandName": "join", "arguments": [
      {"kind": "option", "preferredName": {"kind": "long", "name": "input"}, "isOptional": false, "isRepeating": true, "shouldDisplay": true},
      {"kind": "option", "preferredName": {"kind": "long", "name": "annotations"}, "isOptional": true, "isRepeating": false, "shouldDisplay": true},
      {"kind": "option", "preferredName": {"kind": "long", "name": "output"}, "isOptional": true, "isRepeating": false, "shouldDisplay": true}]}]}]}}
"""#.utf8)

struct CommandToolTests {
    private let measure: CommandTool
    private let join: CommandTool

    init() throws {
        let tools = try CommandTool.all(inHelp: help, except: [["mcp"]])
        #expect(tools.map(\.name) == ["image_measure", "image_join"])
        (measure, join) = (tools[0], tools[1])
    }

    @Test func `What an agent sends becomes the options of the command`() throws {
        let line = try measure.line(for: ["input": "/a b.png", "around": [20, 40, 300, 120], "smart": true])
        #expect(line.arguments == ["image", "measure", "--input=/a b.png", "--around=20,40,300,120", "--smart", "--json"])
        #expect(line.input == nil)
    }

    @Test func `A value never turns into another option`() throws {
        #expect(try measure.line(for: ["input": "--smart"]).arguments == ["image", "measure", "--input=--smart", "--json"])
        #expect(try join.line(for: ["input": ["/a.png", "--output"]]).arguments == ["image", "join", "--input", "/a.png", "./--output"])
    }

    @Test func `Annotations go in through stdin`() throws {
        let line = try join.line(for: ["input": ["/a.png"], "annotations": [["type": "counter", "at": [1, 2]]]])
        #expect(line.arguments.last == "--annotations=-")
        let sent = try JSONDecoder().decode(JSONValue.self, from: #require(line.input))
        #expect(sent == [["type": "counter", "at": [1, 2]]])
    }

    @Test func `What the command doesn't know is refused by name`() {
        #expect { try measure.line(for: ["imput": "/a.png"]) } throws: { $0.localizedDescription.contains("imput") && $0.localizedDescription.contains("around") }
        #expect(throws: CommandTool.Mistake.self) { try measure.line(for: ["input": "-"]) }
        #expect(throws: CommandTool.Mistake.self) { try measure.line(for: ["input": "/a.png", "smart": "yes"]) }
    }
}

struct ToolServerTests {
    /// Sends the messages to a server and gives back everything it says before `count` answers are there.
    private func talk(_ messages: [JSONValue], answers count: Int, run: @escaping ToolServer.Run = { _, _ in .init(text: ["12"]) }) async throws -> [JSONValue] {
        let (answers, output) = AsyncStream<JSONValue>.makeStream()
        let server = try ToolServer(version: "1.2.3", instructions: "Measure.", tools: CommandTool.all(inHelp: help), run: run) { data in
            if data.last == UInt8(ascii: "\n"), let answer = try? JSONDecoder().decode(JSONValue.self, from: data) { output.yield(answer) }
        }
        let (lines, input) = AsyncStream<String>.makeStream()
        for message in messages { try input.yield(String(decoding: JSONEncoder().encode(message), as: UTF8.self)) }
        let serving = Task { await server.serve(lines) }
        var received: [JSONValue] = []
        if count > 0 {
            for await answer in answers {
                received.append(answer)
                if received.count == count { break }
            }
        }
        input.finish()
        await serving.value
        return received
    }

    @Test(arguments: [("2025-06-18", "2025-06-18"), ("1999-01-01", "2025-11-25")])
    func `An agent with the older way in gets a version it knows`(asked: String, answered: String) async throws {
        let answers = try await talk([
            ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": .string(asked), "capabilities": [:]]],
            ["jsonrpc": "2.0", "method": "notifications/initialized"],
            ["jsonrpc": "2.0", "id": "two", "method": "ping"],
        ], answers: 2)
        #expect(answers[0]["result"]?["protocolVersion"]?.string == answered)
        #expect(answers[0]["result"]?["serverInfo"]?["version"] == "1.2.3")
        #expect(answers[1]["id"] == "two")
    }

    @Test func `An agent with the newer way in finds the tools`() async throws {
        let meta: JSONValue = ["_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [:]]]
        let answers = try await talk([
            ["jsonrpc": "2.0", "id": 1, "method": "server/discover", "params": meta], ["jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": meta],
        ], answers: 2)
        #expect(answers.allSatisfy { $0["result"]?["resultType"] == "complete" && $0["result"]?["ttlMs"] != nil && $0["result"]?["cacheScope"] != nil })
        guard case let .array(tools)? = answers[1]["result"]?["tools"], let measure = tools.first(where: { $0["name"] == "image_measure" }) else {
            Issue.record("no tools")
            return
        }
        #expect(measure["description"] == "Find the size.\n\nPixels only.")
        #expect(measure["annotations"]?["readOnlyHint"] == true)
        #expect(measure["inputSchema"]?["required"] == ["input"])
        #expect(measure["inputSchema"]?["properties"]?["json"] == nil)
        #expect(measure["inputSchema"]?["properties"]?["smart"]?["type"] == "boolean")
        #expect(measure["inputSchema"]?["properties"]?["input"]?["description"] == "Image file.")
    }

    @Test func `A version nobody knows is refused with the ones that work`() async throws {
        let answers = try await talk([
            ["id": 1, "method": "tools/list", "params": ["_meta": ["io.modelcontextprotocol/protocolVersion": "2099-01-01"]]],
        ], answers: 1)
        #expect(answers[0]["error"]?["code"] == -32022)
        #expect(answers[0]["error"]?["data"]?["requested"] == "2099-01-01")
    }

    @Test func `A tool that fails still answers, and an unknown one is an error`() async throws {
        let answers = try await talk([
            ["id": 1, "method": "tools/call", "params": ["name": "image_measure", "arguments": ["nope": 1]]],
        ], answers: 1) { tool, arguments in
            _ = try tool.line(for: arguments)
            return .init(text: [])
        }
        #expect(answers[0]["result"]?["isError"] == true)
        let unknown = try await talk([["id": 1, "method": "tools/call", "params": ["name": "history_delete"]]], answers: 1)
        #expect(unknown[0]["error"]?["code"] == -32602)
    }

    @Test func `A picture comes along with the words`() async throws {
        let answers = try await talk([["id": 1, "method": "tools/call", "params": ["name": "image_join"]]], answers: 1) { _, _ in
            .init(text: ["seen"], picture: Data([1, 2, 3]))
        }
        #expect(answers[0]["result"]?["content"] == [
            ["type": "text", "text": "seen"], ["type": "image", "data": "AQID", "mimeType": "image/jpeg"],
        ])
    }

    /// Somebody can take minutes to press Return on a capture.
    @Test func `A tool that waits holds up nobody, and ends when it is cancelled`() async throws {
        let wasCancelled = Mutex(false)
        let answers = try await talk([
            ["id": 1, "method": "tools/call", "params": ["name": "image_join"]],
            ["id": 2, "method": "tools/call", "params": ["name": "image_measure"]],
            ["method": "notifications/cancelled", "params": ["requestId": 1]],
            ["id": 3, "method": "ping"],
        ], answers: 2) { tool, _ in
            guard tool.name == "image_join" else { return .init(text: ["12"]) }
            do { try await Task.sleep(for: .seconds(60)) } catch { wasCancelled.withLock { $0 = true } }
            return .init(text: ["late"])
        }
        #expect(Set(answers.compactMap { $0["id"] }) == [2, 3])
        #expect(wasCancelled.withLock { $0 })
    }
}
