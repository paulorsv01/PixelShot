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

    static let bundleIdentifier = bundle?.bundleIdentifier ?? "com.pixelshot.app"
    static let version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
    static let store = ShotStore(root: AppFolder.history(bundleIdentifier: bundleIdentifier))

    static func record(_ id: UUID) throws -> ShotRecord {
        guard let record = try? store.record(id) else {
            throw Failure("No capture with the identifier \(id.uuidString).\n  List them with: pixelshot history list")
        }
        return record
    }

    /// Sends a request and waits for the user, opening the app first when it isn't running.
    static func capture(_ target: CaptureTarget) async throws -> UUID {
        let answer = try await ask(
            .capture(target), saying: "Waiting for PixelShot. If the screen freezes, press Return on it to allow the capture."
        )
        guard case let .captured(id) = answer else {
            Console.message("The capture was refused.")
            throw Exit.refused
        }
        return id
    }

    /// Returns what is on the picture, and says what would be hard to read there.
    static func show(_ id: UUID, annotations: [Annotation], waits: Bool) async throws -> ShotDocument {
        let answer = try await ask(
            .show(id, annotations: annotations, waits: waits),
            saying: waits ? "Waiting until Done is pressed in PixelShot." : nil
        )
        guard case let .shown(document, problems) = answer else {
            Console.message("The window was closed without pressing Done.")
            throw Exit.refused
        }
        for problem in problems { Console.message("Warning: \(problem)") }
        return document
    }

    static func compare(_ id: UUID, before: UUID) async throws { _ = try await ask(.compare(id, before: before), saying: nil) }

    private static func ask(_ request: HostRequest, saying message: String?) async throws -> HostResponse {
        var line = try JSONEncoder().encode(request)
        line.append(UInt8(ascii: "\n"))
        let socket = try await connect()
        defer { close(socket) }
        if let message { Console.message(message) }
        let answer = try JSONDecoder().decode(HostResponse.self, from: exchange(line, on: socket))
        if case let .failed(message) = answer { throw Failure(message) }
        return answer
    }

    static let sandboxed = Failure(
        "macOS keeps this command from PixelShot and the screen, most likely because it runs in a sandbox."
            + "\n  Run it again outside of the sandbox."
    )

    /// What is on the screen, from front to back. Nil when macOS keeps this command from finding out.
    static func windows() -> [[CFString: Any]]? {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]]
    }

    private static func connect() async throws -> Int32 {
        let path = HostRequest.socketURL(bundleIdentifier: bundleIdentifier).path(percentEncoded: false)
        if let socket = try open(path) { return socket }
        guard !isRunning else { throw turnedOff }
        guard let app = bundle?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            throw Failure("PixelShot is not installed. Get it at https://github.com/paulorsv01/PixelShot")
        }
        Console.message("Opening PixelShot…")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        } catch where windows() == nil {
            // Inside a sandbox macOS calls the app corrupt, which would send people to install it again.
            throw sandboxed
        }
        for _ in 0 ..< 50 {
            try await Task.sleep(for: .milliseconds(100))
            if let socket = try open(path) { return socket }
        }
        throw isRunning ? turnedOff : Failure("PixelShot did not answer. Open it and try again.")
    }

    private static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty }

    private static let turnedOff = Failure(
        "PixelShot doesn't answer commands."
            + "\n  Turn on “Let commands use PixelShot” in its settings, under Command Line, and run this again."
    )

    /// Nil when nobody listens there, which is how it looks when the app isn't running.
    private static func open(_ path: String) throws -> Int32? {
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
            let reason = errno
            close(descriptor)
            // The socket belongs to this user, so only a sandbox keeps the command from it.
            guard reason != EPERM else { throw sandboxed }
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
