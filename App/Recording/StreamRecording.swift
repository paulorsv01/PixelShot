import AppKit
import PixelKit
import ScreenCaptureKit
import Synchronization

/// Records with the movie writer of the system. It can't pause, so each stretch between pauses goes to its own
/// file and all of them are joined at the end.
final class StreamRecording: ScreenRecording {
    var onEnd: ((RecordingInterruption?) -> Void)?

    private let stream: SCStream
    private let events: StreamEvents
    private let folder: URL
    private var stretches: [Stretch] = []
    /// Nil while paused.
    private var current: Stretch?
    private var isStreaming = true
    private var watch: Task<Void, Never>?

    /// A movie needs room to be closed properly, so recording ends before the disk is really full.
    private static let reservedBytes = 1_000_000_000

    init(
        filter: SCContentFilter, configuration: SCStreamConfiguration, window: CGWindowID?, display: CGDirectDisplayID
    ) async throws {
        let events = StreamEvents()
        self.events = events
        stream = SCStream(filter: filter, configuration: configuration, delegate: events)
        folder = URL.untilNextLaunch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            guard !isDiskFull else { throw RecordingError.diskFull }
            // Before the stream starts, so that the file has the very first frame.
            try startStretch()
            try await stream.startCapture()
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        watch = Task { [weak self] in await self?.watch(window: window, display: display) }
    }

    func pause() async throws {
        guard let current else { return }
        self.current = nil
        try stream.removeRecordingOutput(current.output)
        try await current.finished()
    }

    func resume() async throws {
        guard current == nil, isStreaming else { return }
        try startStretch()
    }

    func stop() async throws -> URL {
        await endStream()
        var parts: [URL] = []
        for stretch in stretches {
            // An interrupted stretch can report a failure and still leave a good file.
            try? await stretch.finished()
            if (try? await MovieFile.details(stretch.url)) != nil { parts.append(stretch.url) }
        }
        guard let first = parts.first else {
            try? FileManager.default.removeItem(at: folder)
            throw RecordingError.nothingRecorded
        }
        if parts.count == 1, try await MovieFile.audioTrackCount(first) < 2 { return first }
        let joined = folder.appending(path: "joined.mp4")
        try await MovieFile.join(parts, to: joined)
        parts.forEach { try? FileManager.default.removeItem(at: $0) }
        return joined
    }

    func discard() async {
        await endStream()
        for stretch in stretches { try? await stretch.finished() }
        try? FileManager.default.removeItem(at: folder)
    }

    private func startStretch() throws {
        let url = folder.appending(path: "\(stretches.count).mp4")
        let stretch = Stretch(url) { [weak self] error in
            Task { @MainActor in await self?.stretchEnded(url, error) }
        }
        try stream.addRecordingOutput(stretch.output)
        stretches.append(stretch)
        current = stretch
    }

    private func endStream() async {
        watch?.cancel()
        guard isStreaming else { return }
        isStreaming = false
        try? await stream.stopCapture()
    }

    // MARK: - Interruptions

    /// The stream says when macOS stops it. A closed window and a full disk go by without a word, and the
    /// recording would go on with a still picture or lose everything.
    private func watch(window: CGWindowID?, display: CGDirectDisplayID) async {
        let visibility = window.map(WindowVisibility.init)
        while !Task.isCancelled {
            if let error = events.stopError {
                isStreaming = false
                return end(Self.reason(error, display: display))
            }
            if visibility?.isGone == true { return end(.windowClosed) }
            if isDiskFull { return end(.diskFull) }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// The button of macOS only closes the file. The stream goes on without a word, and so would the clock.
    private func stretchEnded(_ url: URL, _ error: (any Error)?) async {
        func isOwnDoing() -> Bool { !isStreaming || current?.url != url }
        guard !isOwnDoing() else { return }
        // When the whole stream stops, its file ends too, and the reason comes right after.
        try? await Task.sleep(for: .milliseconds(100))
        guard !isOwnDoing(), events.stopError == nil else { return }
        end(error == nil ? nil : isDiskFull ? .diskFull : .stoppedBySystem)
    }

    private func end(_ reason: RecordingInterruption?) {
        onEnd?(reason)
        onEnd = nil
    }

    private static func reason(_ error: any Error, display: CGDirectDisplayID) -> RecordingInterruption? {
        if (error as? SCStreamError)?.code == .userStopped { return nil }
        if #available(macOS 27, *), (error as? SCStreamError)?.code == .insufficientStorage { return .diskFull }
        return NSScreen.screens.contains { $0.displayID == display } ? .stoppedBySystem : .displayDisconnected
    }

    private var isDiskFull: Bool {
        let values = try? URL.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return (values?.volumeAvailableCapacity).map { $0 < Self.reservedBytes } ?? false
    }
}

enum RecordingError: LocalizedError {
    case diskFull, nothingRecorded, microphoneUnavailable, cameraUnavailable

    var errorDescription: String? {
        switch self {
        case .diskFull: String(localized: "There isn't enough free space on the disk to record.")
        case .nothingRecorded: String(localized: "Nothing was recorded.")
        case .microphoneUnavailable: String(localized: "The microphone chosen for recordings is not connected.")
        case .cameraUnavailable: String(localized: "The camera chosen for recordings is not connected, or another app keeps it for itself.")
        }
    }
}

/// Tells a window that was closed, minimized or hidden from one that is only on another Space.
private final class WindowVisibility {
    private let id: CGWindowID
    private var changedSpace = false
    private var observer: (any NSObjectProtocol)?

    init(_ id: CGWindowID) {
        self.id = id
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.changedSpace = true } }
    }

    isolated deinit {
        observer.map(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    var isGone: Bool {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[CFString: Any]]
        guard let window = list?.first else { return true }
        if window[kCGWindowIsOnscreen] as? Bool == true {
            changedSpace = false
            return false
        }
        return !changedSpace
    }
}

/// One file of a recording.
private final class Stretch {
    let url: URL
    let output: SCRecordingOutput
    private let events: StretchEvents

    init(_ url: URL, onEnd: @escaping @Sendable ((any Error)?) -> Void) {
        self.url = url
        events = StretchEvents(onEnd)
        let configuration = SCRecordingOutputConfiguration()
        configuration.outputURL = url
        configuration.outputFileType = .mp4
        output = SCRecordingOutput(configuration: configuration, delegate: events)
    }

    /// Returns once the file is complete. Reading it earlier gives a movie that doesn't open.
    func finished() async throws { for try await _ in events.end {} }
}

private nonisolated final class StretchEvents: NSObject, SCRecordingOutputDelegate {
    let end: AsyncThrowingStream<Never, Error>
    private let continuation: AsyncThrowingStream<Never, Error>.Continuation
    private let onEnd: @Sendable ((any Error)?) -> Void

    init(_ onEnd: @escaping @Sendable ((any Error)?) -> Void) {
        (end, continuation) = AsyncThrowingStream.makeStream()
        self.onEnd = onEnd
    }

    func recordingOutputDidFinishRecording(_: SCRecordingOutput) { finish(nil) }
    func recordingOutput(_: SCRecordingOutput, didFailWithError error: Error) { finish(error) }

    private func finish(_ error: (any Error)?) {
        continuation.finish(throwing: error)
        onEnd(error)
    }
}

private nonisolated final class StreamEvents: NSObject, SCStreamDelegate {
    private let error = Mutex<(any Error)?>(nil)
    var stopError: (any Error)? { error.withLock { $0 } }

    func stream(_: SCStream, didStopWithError error: Error) { self.error.withLock { $0 = error } }
}
