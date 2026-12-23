import AVFoundation

/// A recording with its edit, ready to be written or to give single pictures.
struct FinishedMovie {
    let asset: AVAsset
    /// Frames that go through a composition are always drawn again, so nothing of what was cut goes along with them.
    let composition: AVVideoComposition

    /// More than this only makes a file bigger. A clip that plays faster would have it otherwise.
    private static let framesPerSecond: CMTimeScale = 60

    init(_ url: URL, edit: MovieEdit) async throws {
        let recording = AVURLAsset(url: url)
        let movie = AVMutableComposition()
        for clip in edit.clips {
            let range = CMTimeRange(start: MovieFile.time(clip.start), end: MovieFile.time(clip.end))
            let position = movie.duration
            try await movie.insertTimeRange(range, of: recording, at: position)
            guard clip.speed != 1 else { continue }
            movie.scaleTimeRange(CMTimeRange(start: position, duration: range.duration), toDuration: MovieFile.time(clip.length))
        }
        if edit.isMuted { movie.tracks(withMediaType: .audio).forEach(movie.removeTrack) }

        var configuration = try await AVVideoComposition.Configuration(for: movie)
        if edit.clips.contains(where: { $0.speed > 1 }) {
            configuration.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
            configuration.frameDuration = CMTime(value: 1, timescale: Self.framesPerSecond)
        }
        asset = movie
        composition = AVVideoComposition(configuration: configuration)
    }
}
