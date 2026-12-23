import Foundation

/// A command of `pixelshot` as a tool, for an agent without a terminal. All it says comes from the help of the command.
public struct CommandTool: Sendable {
    /// The way to the command, such as `image` and `measure`.
    public let command: [String]
    private let summary: String
    private let options: [Option]

    private struct Option: Decodable {
        struct Name: Decodable { let name: String }

        let kind: String
        let preferredName: Name?
        let abstract: String?
        let isOptional: Bool
        let isRepeating: Bool
        let shouldDisplay: Bool
        let allValues: [String]?
        let defaultValue: String?

        var name: String { preferredName?.name ?? "" }
        var isFlag: Bool { kind == "flag" }
    }

    private struct Help: Decodable {
        struct Command: Decodable {
            let commandName: String
            let abstract: String?
            let discussion: String?
            let arguments: [Option]?
            let subcommands: [Command]?
        }

        let command: Command
    }

    public struct Mistake: LocalizedError {
        public let errorDescription: String?
    }

    /// What `--experimental-dump-help` prints, without the commands that make no sense or do harm as a tool.
    public static func all(inHelp help: Data, except hidden: Set<[String]> = []) throws -> [CommandTool] {
        func tools(in command: Help.Command, at path: [String]) -> [CommandTool] {
            let subcommands = command.subcommands ?? []
            guard subcommands.isEmpty else {
                return subcommands.filter { $0.commandName != "help" }.flatMap { tools(in: $0, at: path + [$0.commandName]) }
            }
            return hidden.contains(path) ? [] : [CommandTool(path, command)]
        }
        return try tools(in: JSONDecoder().decode(Help.self, from: help).command, at: [])
    }

    private init(_ path: [String], _ help: Help.Command) {
        command = path
        options = (help.arguments ?? []).filter { $0.shouldDisplay && !["", "help", "version"].contains($0.name) }
        // The examples are lines for a terminal.
        let details = (help.discussion ?? "").components(separatedBy: "\n\n").filter { !$0.hasPrefix("Example") }
        summary = ([help.abstract ?? ""] + details).joined(separator: "\n\n")
    }

    public var name: String { command.joined(separator: "_") }

    /// Whether it can write its picture to a file but doesn't have to.
    public var canLeaveOutput: Bool { options.contains { $0.name == "output" && $0.isOptional } }

    /// How the protocol describes a tool.
    var description: JSONValue {
        // The answers are always JSON, so nobody has to ask for it.
        let options = options.filter { $0.name != "json" }
        return [
            "name": .string(name),
            "description": .string(summary),
            "inputSchema": [
                "type": "object",
                "properties": .object(Dictionary(options.map { ($0.name, Self.schema(of: $0)) }) { $1 }),
                "required": .array(options.filter { !$0.isOptional && !$0.isFlag && $0.defaultValue == nil }.map { .string($0.name) }),
                "additionalProperties": false,
            ],
            "annotations": ["readOnlyHint": .bool(!options.contains { $0.name == "output" }), "openWorldHint": false],
        ]
    }

    private static func schema(of option: Option) -> JSONValue {
        let text = (option.abstract ?? "").replacing(/\ Use - for std(in|out)\./, with: "")
        var schema: [String: JSONValue] = ["description": .string(text)]
        if option.isFlag {
            schema["type"] = "boolean"
        } else if option.name == "annotations" {
            schema["description"] = "The annotations, in the format that image_annotate describes."
            schema["type"] = "array"
            schema["items"] = ["type": "object"]
        } else if option.isRepeating {
            schema["type"] = "array"
            schema["items"] = ["type": "string"]
        } else {
            schema["type"] = "string"
            schema["default"] = option.defaultValue.map { .string($0) }
            schema["enum"] = option.allValues.map { .array($0.map { .string($0) }) }
        }
        return .object(schema)
    }

    /// What to run, and what to give it on stdin.
    public func line(for arguments: [String: JSONValue]) throws -> (arguments: [String], input: Data?) {
        if let unknown = arguments.keys.sorted().first(where: { name in !options.contains { $0.name == name } }) {
            throw Mistake(errorDescription: "\(name) has no “\(unknown)”. It takes: \(options.map(\.name).filter { $0 != "json" }.joined(separator: ", ")).")
        }
        var line = command
        var input: Data?
        for option in options {
            if option.name == "json" {
                line.append("--json")
                continue
            }
            guard let value = arguments[option.name], value != .null else { continue }
            switch value {
            case let .bool(isOn) where option.isFlag:
                if isOn { line.append("--\(option.name)") }
            case .array where option.name == "annotations":
                input = try JSONEncoder().encode(value)
                line.append("--annotations=-")
            case let .array(values) where option.isRepeating:
                // A name that starts with a dash would be read as another option.
                line += try ["--\(option.name)"] + values.map { try text($0, of: option) }.map { $0.hasPrefix("-") ? "./\($0)" : $0 }
            case let .array(values):
                try line.append("--\(option.name)=\(values.map { try text($0, of: option) }.joined(separator: ","))")
            default:
                try line.append("--\(option.name)=\(text(value, of: option))")
            }
        }
        return (line, input)
    }

    private func text(_ value: JSONValue, of option: Option) throws -> String {
        switch value {
        // There is no stdin to read from, and stdout has the answer.
        case .string("-"): throw Mistake(errorDescription: "“\(option.name)” needs the path of a file.")
        case let .string(text) where !option.isFlag: return text
        case let .integer(number) where !option.isFlag: return String(number)
        case let .number(number) where !option.isFlag: return String(number)
        default: throw Mistake(errorDescription: "“\(option.name)” can't be \(value.kind).")
        }
    }
}

private extension JSONValue {
    var kind: String {
        switch self {
        case .null: "null"
        case .bool: "true or false"
        case .integer, .number: "a number"
        case .string: "text"
        case .array: "a list"
        case .object: "an object"
        }
    }
}
