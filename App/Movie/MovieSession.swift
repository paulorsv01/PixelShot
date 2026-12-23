import AVFoundation
import Observation
import PixelKit

/// A recording being edited and exported. The original never changes.
@Observable
final class MovieSession {
    enum Format: CaseIterable {
        case movie, gif
    }

    enum Outcome: Equatable {
        case copied(bytes: Int), saved(bytes: Int)
    }

    struct Actions {
        var copy: (URL) throws -> Void
        var save: (URL) throws -> Void
        /// Stores the edit, its movie and its first frame. There is no edit and no movie when nothing was changed.
        var keep: (MovieEdit?, URL?, CGImage) async throws -> Void
        var finish: () -> Void
    }

    let record: ShotRecord
    let duration: TimeInterval
    let player: AVPlayer
    private(set) var edit: MovieEdit { didSet { if edit != oldValue { outcome = nil } } }
    private var past: [MovieEdit] = []
    private var future: [MovieEdit] = []
    /// The moment of the recording on the screen. It never is one that was cut.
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
    /// What there was before the drag that is going on, which is undone as a whole.
    @ObservationIgnored private var beforeDrag: MovieEdit?
    @ObservationIgnored private var export: Task<URL, any Error>?
    /// The last file written and what it was written for, so that saving after copying is instant.
    @ObservationIgnored private var written: (request: Request, url: URL)?

    private struct Request: Equatable {
        let edit: MovieEdit
        let gif: GIFFile.Options?
    }

    init(record: ShotRecord, movie: URL, preferences: Preferences, actions: Actions) {
        self.record = record
        self.movie = movie
        self.preferences = preferences
        self.actions = actions
        let duration = record.duration ?? 0
        self.duration = duration
        let edit = record.edit ?? MovieEdit(duration: duration)
        self.edit = edit
        position = edit.start
        player = AVPlayer(url: movie)
        player.actionAtItemEnd = .pause
        player.currentItem?.audioTimePitchAlgorithm = .spectral
        player.isMuted = edit.isMuted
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

    /// The clip on the screen, which is the one that the tools change.
    var currentClip: Int { edit.clip(at: position) ?? 0 }
    /// How far into the finished movie it is.
    var playedTime: TimeInterval { edit.playedTime(at: position) }

    func togglePlay() {
        guard !isPlaying else { return pause() }
        if position >= edit.end - 0.05 { seek(to: edit.start) }
        isPlaying = true
        player.rate = Float(edit.clips[currentClip].speed)
    }

    /// Shows the frame at a moment, or the closest one that stays.
    func scrub(to seconds: TimeInterval) { seek(to: edit.nearestMoment(to: seconds)) }

    /// Goes over what was cut, like playing does.
    func step(by frames: Int) {
        pause()
        seek(to: edit.moment(playing: playedTime + Double(frames) / 30))
    }

    private func pause() {
        player.pause()
        isPlaying = false
    }

    private func played(to seconds: TimeInterval) {
        guard isPlaying, !isSeeking else { return }
        let index = edit.clip(at: position) ?? 0
        let clip = edit.clips[index]
        if seconds < clip.end, seconds < duration - 0.01 {
            position = max(seconds, clip.start)
        } else if index < edit.clips.count - 1 {
            let next = edit.clips[index + 1]
            if next.start > clip.end { seek(to: next.start) } else { position = max(seconds, next.start) }
            if next.speed != clip.speed { player.rate = Float(next.speed) }
        } else {
            pause()
            seek(to: edit.start)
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
                if self.position != seconds { self.seek(to: self.position) }
            }
        }
    }

    // MARK: - Editing

    /// Nil when the finished movie is the recording itself.
    private var kept: MovieEdit? { edit.changesNothing(of: duration) ? nil : edit }
    var isWhole: Bool { kept == nil && edit.clips.count == 1 }
    var hasChanges: Bool { kept != record.edit }

    var canSplit: Bool { edit.canSplit(at: position) }
    func split() { change { $0.split(at: position) } }

    var canRemoveClip: Bool { edit.clips.count > 1 }
    func removeClip() {
        pause()
        change { $0.remove(currentClip) }
    }

    var speed: Double {
        get { edit.clips[currentClip].speed }
        set {
            change { $0.setSpeed(newValue, of: currentClip) }
            if isPlaying { player.rate = Float(newValue) }
        }
    }

    func toggleSound() { change { $0.isMuted.toggle() } }

    /// Moving an end shows the frame it lands on.
    func moveStart(of clip: Int, to seconds: TimeInterval) {
        drag { $0.moveStart(of: clip, to: seconds) }
        seek(to: edit.clips[clip].start)
    }

    func moveEnd(of clip: Int, to seconds: TimeInterval) {
        drag { $0.moveEnd(of: clip, to: seconds, duration: duration) }
        seek(to: edit.clips[clip].end)
    }

    /// Moves the end of the clip on the screen to where it is.
    func startHere() { change { $0.moveStart(of: currentClip, to: position) } }
    func endHere() { change { $0.moveEnd(of: currentClip, to: position, duration: duration) } }

    private func drag(_ change: (inout MovieEdit) -> Void) {
        pause()
        beforeDrag = beforeDrag ?? edit
        change(&edit)
    }

    func endDrag() {
        guard let before = beforeDrag else { return }
        beforeDrag = nil
        if before != edit { remember(before) }
    }

    func reset() {
        pause()
        change { $0 = MovieEdit(duration: duration) }
    }

    private func change(_ change: (inout MovieEdit) -> Void) {
        let before = edit
        change(&edit)
        guard edit != before else { return }
        remember(before)
        edited()
    }

    private func remember(_ edit: MovieEdit) {
        past.append(edit)
        future = []
    }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    func undo() {
        guard let last = past.popLast() else { return }
        future.append(edit)
        edit = last
        edited()
    }

    func redo() {
        guard let next = future.popLast() else { return }
        past.append(edit)
        edit = next
        edited()
    }

    private func edited() {
        player.isMuted = edit.isMuted
        if edit.clip(at: position) == nil { scrub(to: position) }
    }

    // MARK: - Exporting

    func copy() { send { try self.actions.copy($0); return .copied(bytes: Self.size($0)) } }
    func save() { send { try self.actions.save($0); return .saved(bytes: Self.size($0)) } }
    func cancelExport() { export?.cancel() }
    /// What another app gets, written when it asks.
    func file() async throws -> URL { try await write(Request(edit: edit, gif: format == .gif ? gif : nil)) }
    func finish() { actions.finish() }

    /// Keeps the edit in the history. The original stays next to it.
    func commit() async throws {
        guard hasChanges else { return }
        let kept = kept
        let file = if let kept { try await write(Request(edit: kept, gif: nil)) } else { URL?.none }
        try await actions.keep(kept, file, MovieFile.frame(movie, edit: kept ?? edit))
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
        if request.gif == nil, request.edit.changesNothing(of: duration) { return movie }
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
                try await GIFFile.write(movie, edit: request.edit, options: gif, to: output, progress: report)
            } else {
                try await MovieFile.write(movie, edit: request.edit, to: output, progress: report)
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
