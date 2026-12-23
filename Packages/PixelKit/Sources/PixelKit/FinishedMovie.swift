import AVFoundation
import CoreGraphics

/// A recording, what was made of it, and what it takes to draw that.
public struct FinishedMovie: Hashable, Sendable {
    public let recording: URL
    public let edit: MovieEdit
    /// Pixels of the recording per point of the screen.
    public let scale: CGFloat
    public let wallpaper: CGImage?
    /// What the zooms follow.
    public let pointer: PointerTrack?

    public init(_ recording: URL, edit: MovieEdit, scale: CGFloat = 1, wallpaper: CGImage? = nil, pointer: PointerTrack? = nil) {
        self.recording = recording
        self.edit = edit
        self.scale = scale
        self.wallpaper = wallpaper
        self.pointer = pointer
    }

    /// More than this only makes a file bigger. A clip that plays faster would have it otherwise.
    private static let framesPerSecond: CMTimeScale = 60

    /// Only what stays, ready to be written or to give single pictures.
    ///
    /// Frames that go through a composition are always drawn again, so nothing of what was cut goes along with them.
    func assembled(maxPixels: Int? = nil) async throws -> (asset: AVAsset, composition: AVVideoComposition) {
        let asset = AVURLAsset(url: recording)
        let movie = AVMutableComposition()
        for clip in edit.clips {
            let range = CMTimeRange(start: MovieFile.time(clip.start), end: MovieFile.time(clip.end))
            let position = movie.duration
            try await movie.insertTimeRange(range, of: asset, at: position)
            guard clip.speed != 1 else { continue }
            movie.scaleTimeRange(CMTimeRange(start: position, duration: range.duration), toDuration: MovieFile.time(clip.length))
        }
        if edit.isMuted { movie.tracks(withMediaType: .audio).forEach(movie.removeTrack) }
        guard let screen = movie.tracks(withMediaType: .video).first else { throw MovieFileError.unreadable }

        var configuration = try await AVVideoComposition.Configuration(for: movie)
        if edit.clips.contains(where: { $0.speed > 1 }) || edit.look.needsEveryFrame { configuration.setFrameRate(Self.framesPerSecond) }
        let isSmaller = maxPixels.map { CGFloat($0) < max(screen.naturalSize.width, screen.naturalSize.height) } ?? false
        if !edit.look.changesNoPicture || isSmaller {
            try await configuration.draw(frame(maxPixels: maxPixels) { [edit] in edit.moment(playing: $0) }, over: CMTimeRange(start: .zero, duration: movie.duration), screen: screen.trackID)
        }
        return (movie, AVVideoComposition(configuration: configuration))
    }

    /// Shows the whole recording the way the finished movie will look, no larger than `maxPixels`. Nil when that is how it already
    /// looks.
    public func preview(maxPixels: Int) async throws -> AVVideoComposition? {
        guard !edit.look.changesNoPicture else { return nil }
        let asset = AVURLAsset(url: recording)
        guard let screen = try await asset.loadTracks(withMediaType: .video).first else { throw MovieFileError.unreadable }
        var configuration = try await AVVideoComposition.Configuration(for: asset)
        if edit.look.needsEveryFrame { configuration.setFrameRate(Self.framesPerSecond) }
        try await configuration.draw(
            frame(maxPixels: maxPixels) { $0 }, over: CMTimeRange(start: .zero, duration: asset.load(.duration)), screen: screen.trackID
        )
        return AVVideoComposition(configuration: configuration)
    }

    private func frame(maxPixels: Int? = nil, moment: @escaping @Sendable (TimeInterval) -> TimeInterval) async throws -> MovieFrame {
        let details = try await MovieFile.details(recording)
        // Enough to tell the main colour of the picture.
        let poster = try await MovieFile.filmstrip(recording, count: 1, height: 200).first
        guard let poster else { throw MovieFileError.unreadable }
        var covered: [CGImage?] = []
        for cover in edit.look.covers {
            try await covered.append(cover.isSolid ? nil : MovieFile.frame(recording, at: cover.start).cropping(to: cover.area.cgRect))
        }
        return MovieFrame(
            edit.look, width: details.width, height: details.height, scale: scale, maxPixels: maxPixels, poster: poster, wallpaper: wallpaper,
            pointer: pointer, covered: covered, moment: moment
        )
    }
}

private extension AVVideoComposition.Configuration {
    /// A recording only has a frame when something changed. What moves over it needs frames of its own.
    mutating func setFrameRate(_ framesPerSecond: CMTimeScale) {
        sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        frameDuration = CMTime(value: 1, timescale: framesPerSecond)
    }

    mutating func draw(_ frame: MovieFrame, over range: CMTimeRange, screen: CMPersistentTrackID) {
        customVideoCompositorClass = MovieCompositor.self
        instructions = [FrameInstruction(timeRange: range, screen: screen, camera: nil, painter: frame)]
        renderSize = frame.size
    }
}
