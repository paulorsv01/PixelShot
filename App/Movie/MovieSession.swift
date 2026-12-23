import AVFoundation
import Observation
import PixelKit

/// A recording being edited and exported. The original only changes to lose what was redacted.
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
        var keep: (Kept) async throws -> Void
        var saveSubtitles: (String) -> Void
        var finish: () -> Void
    }

    /// What goes into the history.
    struct Kept {
        /// Nil, like its movie, when nothing changed that the original doesn't show.
        let edit: MovieEdit?
        let movie: URL?
        /// What the original becomes when something in it was redacted.
        let redacted: URL?
        let firstFrame: CGImage
        let wallpaper: CGImage?
    }

    /// What is being pointed out on the picture, which shows all of the recording meanwhile.
    enum Tool: Equatable {
        case crop, zoom(MovieZoom.ID), cover(MovieCover.ID?)
    }

    let record: ShotRecord
    let duration: TimeInterval
    let player: AVPlayer
    private(set) var edit: MovieEdit {
        didSet {
            if edit != oldValue { outcome = nil }
            if edit.look != oldValue.look { refreshPreview() }
        }
    }
    var tool: Tool? {
        didSet {
            guard tool != oldValue else { return }
            if tool != nil { pause() }
            refreshPreview()
        }
    }
    private(set) var hasSound = false
    /// While what is said is being written down.
    private(set) var isListening = false
    private(set) var heardNothing = false
    /// Of the desktop, for the backdrop. It can arrive after the window opens.
    var wallpaper: CGImage? { didSet { refreshPreview() } }
    /// What a crop is held to. Automatic leaves it free.
    private(set) var cropRatio = Backdrop.Ratio.automatic
    private var lastFill = Backdrop.Fill.wallpaper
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

    /// Nil is as large as it is.
    var movieSize: Int? {
        get { preferences.movieMaxPixels.flatMap { movieSizes.contains($0) ? $0 : nil } }
        set {
            preferences.movieMaxPixels = newValue
            outcome = nil
        }
    }

    /// The ones that make this one smaller.
    var movieSizes: [Int] { [3840, 2560, 1920, 1280].filter { CGFloat($0) < max(finishedSize.width, finishedSize.height) } }

    static let gifSizes = [480, 640, 800, 1200, 1600]
    static let gifRates = [10, 15, 24, 30]
    /// From 0 to 1 while a file is being written. Nil otherwise.
    private(set) var progress: Double?
    private(set) var outcome: Outcome?
    private(set) var failure: String?

    @ObservationIgnored private let movie: URL
    /// Where the pointer went. Nil for a recording without it, or from before 0.4.
    @ObservationIgnored let pointer: PointerTrack?
    @ObservationIgnored private let actions: Actions
    @ObservationIgnored private let listen: Listen
    typealias Listen = (URL, Locale) async throws -> [SpeechReader.Word]
    private let preferences: Preferences
    @ObservationIgnored private let folder = URL.untilNextLaunch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var isSeeking = false
    /// What there was before the drag that is going on, which is undone as a whole.
    @ObservationIgnored private var beforeDrag: MovieEdit?
    /// What the player draws, and whether something changed since it started to be prepared.
    @ObservationIgnored private var preview: FinishedMovie?
    @ObservationIgnored private var isPreparingPreview = false
    @ObservationIgnored private var export: Task<URL, any Error>?
    /// The last file written and what it was written for, so that saving after copying is instant.
    @ObservationIgnored private var written: (request: Request, url: URL)?

    private struct Request: Equatable {
        enum Output: Equatable {
            case movie(maxPixels: Int?), gif(GIFFile.Options)
        }

        let movie: FinishedMovie
        var output = Output.movie(maxPixels: nil)
    }

    init(
        record: ShotRecord, movie: URL, wallpaper: CGImage? = nil, pointer: PointerTrack? = nil, preferences: Preferences,
        listen: @escaping Listen = { try await SpeechReader.words(in: $0, language: $1) }, actions: Actions
    ) {
        self.record = record
        self.movie = movie
        self.pointer = pointer
        self.preferences = preferences
        self.actions = actions
        self.listen = listen
        let duration = record.duration ?? 0
        self.duration = duration
        let edit = record.edit ?? MovieEdit(duration: duration)
        self.edit = edit
        self.wallpaper = wallpaper
        position = edit.start
        player = AVPlayer(url: movie)
        player.actionAtItemEnd = .pause
        player.currentItem?.audioTimePitchAlgorithm = .spectral
        player.isMuted = edit.isMuted
        seek(to: position)
        refreshPreview()
        Task { hasSound = await SpeechReader.hasSound(movie) }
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
        tool = nil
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

    // MARK: - Picture

    /// Enough for the size of a window. The finished movie is drawn in full.
    private static let previewPixels = 1920
    var bounds: PixelRect { PixelRect(x: 0, y: 0, width: record.pixelWidth, height: record.pixelHeight) }
    var finishedSize: CGSize { edit.look.size(width: record.pixelWidth, height: record.pixelHeight, scale: record.scale) }
    /// Of what is on the screen, which is the whole recording while a tool is in use.
    var shownSize: CGSize { tool == nil ? finishedSize : bounds.cgRect.size }

    private func finished(_ edit: MovieEdit) -> FinishedMovie {
        FinishedMovie(movie, edit: edit, scale: record.scale, wallpaper: edit.look.backdrop.usesWallpaper ? wallpaper : nil, pointer: pointer)
    }

    /// A slider changes the picture faster than it can be prepared, so what comes in the meantime waits for its turn.
    private func refreshPreview() {
        guard !isPreparingPreview else { return }
        isPreparingPreview = true
        Task {
            defer { isPreparingPreview = false }
            while true {
                var shown = MovieEdit(duration: duration)
                shown.look = tool == nil ? edit.look : edit.look.onlyCovers
                let wanted = finished(shown)
                guard wanted != preview else { return }
                preview = wanted
                player.currentItem?.videoComposition = try? await wanted.preview(maxPixels: Self.previewPixels)
                // A paused player goes on showing the picture that it already drew.
                if !isPlaying { seek(to: position) }
            }
        }
    }

    var canResetCrop: Bool { edit.look.crop != nil }
    func resetCrop() { change { $0.look.crop = nil } }

    func previewCrop(_ area: PixelRect) { drag { $0.look.crop = area == bounds ? nil : area } }

    /// Starts with the largest area of that ratio.
    func setCropRatio(_ ratio: Backdrop.Ratio) {
        cropRatio = ratio
        guard let ratio = ratio.value else { return }
        let area = PixelRect(ratio: ratio, within: bounds, around: (edit.look.crop ?? bounds).center)
        change { $0.look.crop = area == bounds ? nil : area }
    }

    func setBackdrop(_ change: (inout Backdrop) -> Void) { self.change { change(&$0.look.backdrop) } }
    func previewBackdrop(_ change: (inout Backdrop) -> Void) { drag { change(&$0.look.backdrop) } }

    func toggleBackdrop() {
        let fill = edit.look.backdrop.fill
        if fill != .none { lastFill = fill }
        setBackdrop { $0.fill = fill == .none ? lastFill : .none }
    }

    // MARK: - Zooms

    var zoom: MovieZoom? {
        guard case let .zoom(id) = tool else { return nil }
        return edit.look.zooms.first { $0.id == id }
    }

    var canZoomHere: Bool { zoomHere != nil || edit.look.room(forZoomAt: position, duration: duration) != nil }
    private var zoomHere: MovieZoom? { edit.look.zooms.first { $0.start <= position && position < $0.end } }
    var canZoomOnClicks: Bool { pointer?.clicks.isEmpty == false }

    /// Goes to the zoom under the playhead, or makes one there.
    func openZoom() {
        if let zoomHere { return tool = .zoom(zoomHere.id) }
        var id: MovieZoom.ID?
        change { id = $0.look.addZoom(at: position, duration: duration) }
        id.map { tool = .zoom($0) }
    }

    /// Takes the place of all others, since it knows about every click.
    func zoomOnClicks() {
        guard let pointer else { return }
        change { $0.look.setZooms(pointer.zooms(duration: duration)) }
    }

    func select(_ zoom: MovieZoom) {
        tool = .zoom(zoom.id)
        if position < zoom.start || position >= zoom.end { scrub(to: (zoom.start + zoom.end) / 2) }
    }

    func removeZoom() {
        guard let zoom else { return }
        change { $0.look.removeZoom(zoom.id) }
    }

    func moveZoom(_ id: MovieZoom.ID, to start: TimeInterval) { drag { $0.look.moveZoom(id, to: start, duration: duration) } }
    func startZoom(_ id: MovieZoom.ID, at moment: TimeInterval) { drag { $0.look.startZoom(id, at: moment) } }
    func endZoom(_ id: MovieZoom.ID, at moment: TimeInterval) { drag { $0.look.endZoom(id, at: moment, duration: duration) } }

    func previewZoomScale(_ scale: CGFloat) {
        guard let zoom else { return }
        drag { $0.look.changeZoom(zoom.id) { $0.scale = scale } }
    }

    /// Without the pointer, it stays on what it shows at this moment.
    func setZoomFollowsPointer(_ follows: Bool) {
        guard let zoom, let area = zoomArea?.cgRect else { return }
        change { $0.look.changeZoom(zoom.id) { $0.center = follows ? nil : CGPoint(x: area.midX, y: area.midY) } }
    }

    /// What the chosen zoom shows once it is there.
    var zoomArea: PixelRect? {
        guard let zoom else { return nil }
        let area = edit.look.path(width: record.pixelWidth, height: record.pixelHeight, pointer: pointer).closeView(of: zoom, at: position)
        return PixelRect(x: Int(area.minX), y: Int(area.minY), width: Int(area.width), height: Int(area.height))
    }

    /// The part that stays after cropping, which no zoom leaves.
    var zoomBounds: PixelRect { edit.look.crop ?? bounds }

    func previewZoomArea(_ area: PixelRect) {
        guard let zoom else { return }
        let scales = MovieZoom.scales
        drag {
            $0.look.changeZoom(zoom.id) {
                // Moving it doesn't change its size, which rounding to pixels would do.
                if abs(CGFloat(zoomBounds.width) / $0.scale - CGFloat(area.width)) > 1 {
                    $0.scale = min(max(CGFloat(zoomBounds.width) / CGFloat(area.width), scales.lowerBound), scales.upperBound)
                }
                $0.center = CGPoint(x: area.cgRect.midX, y: area.cgRect.midY)
            }
        }
    }

    // MARK: - Redactions

    var isCovering: Bool { if case .cover = tool { true } else { false } }
    var cover: MovieCover? {
        guard case let .cover(id?) = tool else { return nil }
        return edit.look.covers.first { $0.id == id }
    }

    /// The ones on the screen that are not in use.
    var otherCovers: [MovieCover] { edit.look.covers.filter { $0.id != cover?.id && $0.isShown(at: position) } }

    /// The first area that is drawn while none is chosen is a new one.
    func previewCover(_ area: PixelRect) {
        drag {
            if let cover { $0.look.changeCover(cover.id) { $0.area = area } } else { tool = .cover($0.look.addCover(area, isSolid: redactionLook == .solid)) }
        }
    }

    func startCover(_ id: MovieCover.ID, at moment: TimeInterval) { drag { $0.look.startCover(id, at: moment, duration: duration) } }
    func endCover(_ id: MovieCover.ID, at moment: TimeInterval) { drag { $0.look.endCover(id, at: moment, duration: duration) } }
    func moveCover(_ id: MovieCover.ID, to start: TimeInterval) { drag { $0.look.moveCover(id, to: start, duration: duration) } }

    func removeCover() {
        guard let cover else { return }
        change { $0.look.removeCover(cover.id) }
    }

    /// Of the chosen one and of the next ones.
    var redactionLook: Layer.RedactionLook {
        get { (cover?.isSolid ?? (preferences.redactionLook == .solid)) ? .solid : .pixelated }
        set {
            preferences.redactionLook = newValue
            if let cover { change { $0.look.changeCover(cover.id) { $0.isSolid = newValue == .solid } } }
        }
    }

    // MARK: - Captions

    /// The one on the screen.
    var caption: MovieCaption? { edit.look.caption(at: position) }

    var captionLanguage: String {
        get { preferences.captionLanguage ?? Locale.current.identifier(.bcp47) }
        set {
            preferences.captionLanguage = newValue
            heardNothing = false
        }
    }

    func writeCaptions() {
        guard !isListening else { return }
        isListening = true
        heardNothing = false
        failure = nil
        Task {
            defer { isListening = false }
            do {
                let captions = try await MovieCaption.captions(of: listen(movie, Locale(identifier: captionLanguage)))
                heardNothing = captions.isEmpty
                change { $0.look.setCaptions(captions) }
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    var canAddCaption: Bool { edit.look.canAddCaption(at: position, duration: duration) }
    func addCaption() { change { $0.look.addCaption(String(localized: "Caption"), at: position, duration: duration) } }

    func previewCaption(_ text: String) {
        guard let caption else { return }
        drag { $0.look.writeCaption(caption.id, text) }
    }

    func select(_ caption: MovieCaption) {
        tool = nil
        if !caption.isShown(at: position) { scrub(to: caption.start) }
    }

    func removeCaption() {
        guard let caption else { return }
        change { $0.look.removeCaption(caption.id) }
    }

    func removeCaptions() { change { $0.look.setCaptions([]) } }
    func setShowsCaptions(_ shows: Bool) { change { $0.look.showsCaptions = shows } }
    func setCaptionsOnTop(_ isOnTop: Bool) { change { $0.look.hasCaptionsOnTop = isOnTop } }
    func startCaption(_ id: MovieCaption.ID, at moment: TimeInterval) { drag { $0.look.startCaption(id, at: moment) } }
    func endCaption(_ id: MovieCaption.ID, at moment: TimeInterval) { drag { $0.look.endCaption(id, at: moment, duration: duration) } }
    func moveCaption(_ id: MovieCaption.ID, to start: TimeInterval) { drag { $0.look.moveCaption(id, to: start, duration: duration) } }
    func cutPauses() { change { $0.cutPauses() } }
    func saveSubtitles() { actions.saveSubtitles(edit.subtitles) }

    // MARK: - Editing

    /// Nil when the finished movie is the recording itself.
    private var kept: MovieEdit? { edit.changesNothing(of: duration) ? nil : edit }
    var isWhole: Bool { kept == nil && edit.clips.count == 1 }
    var hasChanges: Bool { kept != record.edit }

    var canSplit: Bool { edit.canSplit(at: position) }
    func split() { change { $0.split(at: position) } }

    var canRemoveClip: Bool { edit.clips.count > 1 }
    func removeClip() {
        guard canRemoveClip else { return }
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
        if case .zoom = tool, zoom == nil { tool = nil }
        if isCovering, cover == nil { tool = .cover(nil) }
        player.isMuted = edit.isMuted
        if edit.clip(at: position) == nil { scrub(to: position) }
    }

    // MARK: - Exporting

    func copy() { send { try self.actions.copy($0); return .copied(bytes: Self.size($0)) } }
    func save() { send { try self.actions.save($0); return .saved(bytes: Self.size($0)) } }
    func cancelExport() { export?.cancel() }
    /// What another app gets, written when it asks.
    func file() async throws -> URL { try await write(Request(movie: finished(edit), output: format == .gif ? .gif(gif) : .movie(maxPixels: movieSize))) }
    func finish() { actions.finish() }

    var redacts: Bool { !edit.look.covers.isEmpty }

    /// Keeps the edit in the history, next to the original. What was redacted is gone from both.
    func commit() async throws {
        guard hasChanges else { return }
        var redacted: URL?
        var kept = kept
        let movie = finished(kept ?? edit)
        if redacts {
            var whole = MovieEdit(duration: duration)
            whole.look = edit.look.onlyCovers
            let url = folder.appending(path: "redacted.mp4")
            try? FileManager.default.removeItem(at: url)
            try await FileManager.default.moveItem(at: write(Request(movie: finished(whole))), to: url)
            written = nil
            redacted = url
            // The original has them from now on, and may already be all there is to it.
            kept?.look.removeCovers()
            if kept?.changesNothing(of: duration) == true { kept = nil }
        }
        // Made from the recording and not from the redacted one, to be encoded only once.
        let file = kept == nil ? nil : try await write(Request(movie: movie))
        try await actions.keep(Kept(edit: kept, movie: file, redacted: redacted, firstFrame: MovieFile.frame(movie), wallpaper: movie.wallpaper))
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
        if request.output == .movie(maxPixels: nil), request.movie.edit.changesNothing(of: duration) { return movie }
        if let written, written.request == request { return written.url }
        // Two exports would write over the same file.
        export?.cancel()
        _ = try? await export?.value
        written = nil
        progress = 0
        defer { progress = nil }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = if case .gif = request.output { "recording.gif" } else { "recording.mp4" }
        let output = folder.appending(path: name)
        let report: @Sendable (Double) -> Void = { [weak self] done in Task { @MainActor in self?.advance(to: done) } }
        let export = Task {
            switch request.output {
            case let .gif(options): try await GIFFile.write(request.movie, options: options, to: output, progress: report)
            case let .movie(maxPixels): try await MovieFile.write(request.movie, maxPixels: maxPixels, to: output, progress: report)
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
