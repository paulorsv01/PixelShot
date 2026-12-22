import AppKit
import PixelKit

/// The app this command came with. It owns the history and is the one allowed to see the screen.
enum Host {
    static let bundle: Bundle? = {
        // PixelShot.app/Contents/Helpers/pixelshot, also when called through a link.
        let executable = Bundle.main.executableURL?.resolvingSymlinksInPath()
        let app = executable?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return app.flatMap { $0.pathExtension == "app" ? Bundle(url: $0) : nil }
    }()

    static let bundleIdentifier = bundle?.bundleIdentifier ?? "com.paulorsv01.PixelShot"
    static let version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
    static let store = ShotStore(root: AppFolder.history(bundleIdentifier: bundleIdentifier))

    /// Sends a request and waits for the user, opening the app first when it isn't running.
    static func capture(_ target: CaptureRequest.Target) async throws -> UUID {
        var line = try JSONEncoder().encode(CaptureRequest(target: target))
        line.append(UInt8(ascii: "\n"))
        let socket = try await connect()
        defer { close(socket) }
        Console.message("Waiting for PixelShot. If the screen freezes, press Return on it to allow the capture.")
        let answer = try exchange(line, on: socket)
        switch try JSONDecoder().decode(CaptureResponse.self, from: answer) {
        case let .captured(id): return id
        case .cancelled:
            Console.message("The capture was refused.")
            throw Exit.refused
        case let .failed(message): throw Failure(message)
        }
    }

    private static func connect() async throws -> Int32 {
        let path = CaptureRequest.socketURL(bundleIdentifier: bundleIdentifier).path(percentEncoded: false)
        if let socket = open(path) { return socket }
        guard let app = bundle?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            throw Failure("PixelShot is not installed. Get it at https://github.com/paulorsv01/PixelShot")
        }
        Console.message("Opening PixelShot…")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        for _ in 0 ..< 50 {
            try await Task.sleep(for: .milliseconds(100))
            if let socket = open(path) { return socket }
        }
        throw Failure("PixelShot did not answer. Open it and try again.")
    }

    private static func open(_ path: String) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard status == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    private static func exchange(_ line: Data, on socket: Int32) throws -> Data {
        let handle = FileHandle(fileDescriptor: socket, closeOnDealloc: false)
        try handle.write(contentsOf: line)
        var answer = Data()
        while let data = try handle.read(upToCount: 4096), !data.isEmpty {
            answer += data
            if answer.last == UInt8(ascii: "\n") { return answer }
        }
        throw Failure("PixelShot closed before answering.")
    }
}
