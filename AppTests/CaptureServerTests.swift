import Foundation
import Network
import PixelKit
import Testing
@testable import PixelShot

@MainActor
struct CaptureServerTests {
    /// Socket paths are limited to about a hundred characters, so the name stays short.
    private let url = URL.temporaryDirectory.appending(path: "ps-\(UInt16.random(in: 0 ... .max))/cli.sock")

    private func connect() -> NWConnection {
        let parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        let connection = NWConnection(to: .unix(path: url.path(percentEncoded: false)), using: parameters)
        connection.start(queue: .main)
        return connection
    }

    private func ask(_ request: Data) async throws -> CaptureResponse {
        let connection = connect()
        connection.send(content: request + Data("\n".utf8), completion: .idempotent)
        let answer = try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, error in
                continuation.resume(with: error.map(Result.failure) ?? .success(data ?? Data()))
            }
        }
        return try JSONDecoder().decode(CaptureResponse.self, from: answer)
    }

    @Test func answersEachRequestAndRefusesNonsense() async throws {
        let id = UUID()
        let wanted = CaptureRequest(target: .window(bundleIdentifier: "com.example.app", number: nil))
        let server = CaptureServer(url: url) { $0 == wanted ? .captured(id) : .cancelled }
        try server.start()
        defer { server.stop() }

        #expect(try await ask(JSONEncoder().encode(wanted)) == .captured(id))
        #expect(try await ask(JSONEncoder().encode(CaptureRequest(target: .interactive))) == .cancelled)
        guard case .failed = try await ask(Data("hello".utf8)) else {
            Issue.record("Expected a refusal")
            return
        }
        let folder = url.deletingLastPathComponent().path(percentEncoded: false)
        #expect(try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int == 0o700)
    }

    @Test(.timeLimit(.minutes(1))) func givesUpWhenTheCommandGoesAway() async throws {
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let (cancelled, cancel) = AsyncStream.makeStream(of: Void.self)
        let server = CaptureServer(url: url) { _ in
            start.yield()
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            cancel.yield()
            return .cancelled
        }
        try server.start()
        defer { server.stop() }

        let connection = connect()
        connection.send(
            content: try JSONEncoder().encode(CaptureRequest(target: .interactive)) + Data("\n".utf8), completion: .idempotent
        )
        for await _ in started { break }
        connection.cancel()
        for await _ in cancelled { break }
    }
}
