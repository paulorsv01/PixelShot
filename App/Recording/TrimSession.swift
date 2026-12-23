import AVFoundation
import Observation
import PixelKit

/// A recording being trimmed and exported. The original never changes.
@Observable
final class TrimSession {
    enum Format: CaseIterable {
        case movie, gif
    }

    enum Outcome: Equatable {
        case copied(bytes: Int), saved(bytes: Int)
    }

    struct Actions {
        var copy: (URL) throws -> Void
        var save: (URL) throws -> Void
        /// Stores the trim, its movie and its first frame. There is no trim and no movie when the recording is whole.
        var keep: (ClosedRange<TimeInterval>?, URL?, CGImage) async throws -> Void
        var finish: () -> Void
    }

    /// Shorter than this there is nothing to see, and the two ends would sit on top of each other.
    static let shortest: TimeInterval = 0.2

    let record: ShotRecord
    let duration: TimeInterval
    let player: AVPlayer
    private(set) var range: ClosedRange<TimeInterval>
    private(set) var position: TimeInterval
    private(set) var isPlaying = false
    private(set) var filmstrip: [CGImage] = []
    var format = Format.movie { didSet { outcome = nil } }
    var gif: GIFFile.Options {
        get { preferences.gif }
        set {
            preferences.gif = newValue
            outcome = nil
        }
    }

    static let gifSizes = [480, 640, 800, 1200, 1600]
    static let gifRates = [10, 15, 24, 30]
    /// From 0 to 1 while a file is being written. Nil otherwise.
    private(set) var progress: Double?
    private(set) var outcome: Outcome?
    private(set) var failure: String?

    @ObservationIgnored private let movie: URL
    @ObservationIgnored private let actions: Actions
    private let preferences: Preferences
    @ObservationIgnored private let folder = URL.untilNextLaunch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var export: Task<URL, any Error>?
    /// The last file written and what it was written for, so that saving after copying is instant.
    @ObservationIgnored private var written: (request: Request, url: URL)?

    private struct Request: Equatable {
        let range: ClosedRange<TimeInterval>
        let gif: GIFFile.Options?
    }

    init(record: ShotRecord, movie: URL, preferences: Preferences, actions: Actions) {
        self.record = record
        self.movie = movie
        self.preferences = preferences
        self.actions = actions
        let duration = record.duration ?? 0
        self.duration = duration
        range = record.trim ?? 0 ... duration
        position = record.trim?.lowerBound ?? 0
        player = AVPlayer(url: movie)
        player.actionAtItemEnd = .pause
        seek(to: position)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.played(to: time.seconds) }
        }
    }

    func loadFilmstrip(count: Int, height: Int) async {
        filmstrip = (try? await MovieFile.filmstrip(movie, count: count, height: height)) ?? []
    }

    func close() {
        export?.cancel()
        player.pause()
        timeObserver.map(player.removeTimeObserver)
        timeObserver = nil
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Playing

    func togglePlay() {
        if isPlaying {
            player.pause()
        } else {
            if position >= range.upperBound - 0.05 || position < range.lowerBound { seek(to: range.lowerBound) }
            player.play()
        }
        isPlaying.toggle()
    }

    /// Shows the frame at a moment without leaving the kept part.
    func scrub(to seconds: TimeInterval) { seek(to: min(max(seconds, range.lowerBound), range.upperBound)) }

    func step(by frames: Int) {
        pause()
        scrub(to: position + Double(frames) / 30)
    }

    private func pause() {
        player.pause()
        isPlaying = false
    }

    private func played(to seconds: TimeInterval) {
        guard isPlaying else { return }
        position = min(seconds, range.upperBound)
        if seconds >= range.upperBound || seconds >= duration - 0.01 {
            pause()
            seek(to: range.lowerBound)
        }
    }

    /// A new seek stops the one before it, so a quick drag would show nothing until it ends. Here each one finishes and the
    /// next goes to where the drag is by then.
    private func seek(to seconds: TimeInterval) {
        position = seconds
        guard !isSeeking else { return }
        isSeeking = true
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeeking = false
                if self.position != seconds, !self.isPlaying { self.seek(to: self.position) }
            }
        }
    }

    // MARK: - Trimming

    var isWhole: Bool { range.lowerBound < 0.01 && range.upperBound > duration - 0.01 }
    var hasChanges: Bool { (isWhole ? nil : range) != record.trim }

    /// Moving an end shows the frame it lands on.
    func setStart(_ seconds: TimeInterval) {
        pause()
        outcome = nil
        range = min(max(seconds, 0), max(range.upperBound - Self.shortest, 0)) ... range.upperBound
        seek(to: range.lowerBound)
    }

    func setEnd(_ seconds: TimeInterval) {
        pause()
        outcome = nil
        range = range.lowerBound ... max(min(seconds, duration), min(range.lowerBound + Self.shortest, duration))
        seek(to: range.upperBound)
    }

    func reset() {
        pause()
        outcome = nil
        range = 0 ... duration
    }

    // MARK: - Exporting

    func copy() { send { try self.actions.copy($0); return .copied(bytes: Self.size($0)) } }
    func save() { send { try self.actions.save($0); return .saved(bytes: Self.size($0)) } }
    func cancelExport() { export?.cancel() }
    /// What another app gets, written when it asks.
    func file() async throws -> URL { try await write(Request(range: range, gif: format == .gif ? gif : nil)) }
    func finish() { actions.finish() }

    /// Keeps the trim in the history. The original stays next to it.
    func commit() async throws {
        guard hasChanges else { return }
        let file = isWhole ? nil : try await write(Request(range: range, gif: nil))
        try await actions.keep(isWhole ? nil : range, file, MovieFile.frame(movie, at: range.lowerBound))
        written = nil
    }

    private func send(_ action: @escaping (URL) throws -> Outcome) {
        guard progress == nil else { return }
        failure = nil
        Task {
            do {
                outcome = try await action(file())
            } catch is CancellationError {
                outcome = nil
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func write(_ request: Request) async throws -> URL {
        if request.gif == nil, isWhole { return movie }
        if let written, written.request == request { return written.url }
        // Two exports would write over the same file.
        export?.cancel()
        _ = try? await export?.value
        written = nil
        progress = 0
        defer { progress = nil }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appending(path: request.gif == nil ? "recording.mp4" : "recording.gif")
        let report: @Sendable (Double) -> Void = { [weak self] done in Task { @MainActor in self?.advance(to: done) } }
        let movie = movie
        let export = Task {
            if let gif = request.gif {
                try await GIFFile.write(movie, range: request.range, options: gif, to: output, progress: report)
            } else {
                try await MovieFile.trim(movie, to: request.range, output: output, progress: report)
            }
            try Task.checkCancellation()
            return output
        }
        self.export = export
        let url = try await export.value
        written = (request, url)
        return url
    }

    /// Reports can arrive after the export is over.
    private func advance(to done: Double) {
        if progress != nil { progress = done }
    }

    private static func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
}
