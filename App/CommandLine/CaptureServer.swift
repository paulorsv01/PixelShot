import Foundation
import Network
import PixelKit

/// Listens for requests from the command line on a socket only this user can open.
///
/// Whoever connects has not been granted screen recording by macOS, so answering never means handing
/// over the screen: the app asks the user first, except for apps they chose to allow.
final class CaptureServer {
    private let url: URL
    private let respond: (HostRequest) async -> HostResponse
    private var listener: NWListener?
    /// Plenty for a list of annotations. Pictures never come this way.
    private static let maxRequestBytes = 4 * 1024 * 1024

    init(url: URL, respond: @escaping (HostRequest) async -> HostResponse) {
        self.url = url
        self.respond = respond
    }

    func start() throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false))
        // A socket left behind by a crash would keep the new one from opening.
        try? FileManager.default.removeItem(at: url)

        let parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        parameters.requiredLocalEndpoint = .unix(path: url.path(percentEncoded: false))
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            MainActor.assumeIsolated { self.serve(connection) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
        try? FileManager.default.removeItem(at: url)
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .main)
        read(from: connection, received: Data())
    }

    /// Requests and responses are one line of JSON each.
    private func read(from connection: NWConnection, received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maxRequestBytes) { data, _, isComplete, error in
            MainActor.assumeIsolated {
                let received = received + (data ?? Data())
                if let end = received.firstIndex(of: UInt8(ascii: "\n")) {
                    self.answer(received[..<end], on: connection)
                } else if isComplete || error != nil || received.count >= Self.maxRequestBytes {
                    connection.cancel()
                } else {
                    self.read(from: connection, received: received)
                }
            }
        }
    }

    private func answer(_ line: Data, on connection: NWConnection) {
        let work = Task {
            let response = if let request = try? JSONDecoder().decode(HostRequest.self, from: line) {
                await respond(request)
            } else {
                HostResponse.failed(message: "This version of PixelShot doesn't understand the request.")
            }
            let data = (try? JSONEncoder().encode(response)) ?? Data()
            connection.send(content: data + Data("\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
        // The next read only ends when the command goes away, and nobody is waiting for the capture then.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in work.cancel() }
    }
}
