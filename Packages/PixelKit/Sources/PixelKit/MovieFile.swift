import AVFoundation
import CoreGraphics
import CoreImage

public enum MovieFileError: LocalizedError {
    case unreadable, exportFailed

    public var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "Can't read the recording.")
        case .exportFailed: String(localized: "Can't write the recording.")
        }
    }
}

/// Reads and rewrites recordings. Movies stay on disk, because they can be bigger than the free memory.
public enum MovieFile {
    public struct Details: Hashable, Sendable {
        public let width: Int
        public let height: Int
        public let duration: TimeInterval
        var size: CGSize { CGSize(width: width, height: height) }
    }

    public static func details(_ url: URL) async throws -> Details {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MovieFileError.unreadable }
        let size = try await track.load(.naturalSize)
        return try await Details(width: Int(size.width), height: Int(size.height), duration: asset.load(.duration).seconds)
    }

    /// The picture shown at a moment, exactly and not at the nearest key frame.
    public static func frame(_ url: URL, at seconds: TimeInterval = 0) async throws -> CGImage {
        try await generator(url).image(at: time(seconds)).image
    }

    /// Small pictures spread over the whole movie, for a filmstrip.
    public static func filmstrip(_ url: URL, count: Int, height: Int) async throws -> [CGImage] {
        let duration = try await details(url).duration
        let generator = generator(url)
        generator.maximumSize = CGSize(width: 0, height: height)
        // Nobody can tell a few frames apart at this size, and key frames are much faster to read.
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        let times = (0 ..< count).map { time(duration * (Double($0) + 0.5) / Double(count)) }
        var frames: [CGImage] = []
        for await result in generator.images(for: times) {
            if let image = try? result.image { frames.append(image) }
        }
        return frames
    }

    /// Joins what was recorded between pauses and leaves a single audio track, since many players only play the first.
    public static func join(_ parts: [URL], to output: URL) async throws {
        let composition = AVMutableComposition()
        var end = CMTime.zero
        for part in parts {
            let asset = AVURLAsset(url: part)
            let duration = try await asset.load(.duration)
            try await composition.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: asset, at: end)
            end = end + duration
        }
        let audio = composition.tracks(withMediaType: .audio)
        guard audio.count > 1 else {
            return try await export(composition, preset: AVAssetExportPresetPassthrough, to: output)
        }
        // Without a mix, the export keeps the tracks apart.
        let mix = AVMutableAudioMix()
        mix.inputParameters = audio.map { AVMutableAudioMixInputParameters(track: $0) }
        try await export(composition, mix: mix, to: output)
    }

    public static func audioTrackCount(_ url: URL) async throws -> Int {
        try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).count
    }

    /// Copies a movie from somewhere else into a file like the ones of the recordings, encoding it again only when it has to.
    public static func bring(in url: URL, to output: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw MovieFileError.unreadable }
        let presets = try await [AVAssetExportPresetPassthrough, preset(for: details(url).size)]
        for preset in presets where await AVAssetExportSession.compatibility(ofExportPreset: preset, with: asset, outputFileType: .mp4) {
            do { return try await export(asset, preset: preset, to: output) } catch where preset != presets.last {}
        }
        throw MovieFileError.unreadable
    }

    /// Encodes what stays again. Copying the compressed frames would be faster, but it leaves the seconds before
    /// a cut inside the file, where whoever receives it can recover them.
    ///
    /// `maxPixels` is for the longest side. Reports from 0 to 1 how much is done. Cancelling the task stops it.
    public static func write(
        _ movie: FinishedMovie, maxPixels: Int? = nil, to output: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        let (asset, composition) = try await movie.assembled(maxPixels: maxPixels)
        try await export(asset, composition: composition, to: output, progress: progress)
    }

    /// The first picture of a finished movie.
    public static func frame(_ movie: FinishedMovie) async throws -> CGImage {
        try await generator(movie).image(at: .zero).image
    }

    /// A movie of the camera that was made together with a recording.
    public struct Camera: Sendable {
        public let url: URL
        /// How much earlier than the recording it starts.
        public let lead: TimeInterval
        public let track: CameraTrack

        public init(url: URL, lead: TimeInterval, track: CameraTrack) {
            self.url = url
            self.lead = lead
            self.track = track
        }
    }

    /// Writes the camera and the keys into the picture, for a recording that didn't have them on the screen it recorded.
    ///
    /// A recording only has a frame when something changed. `framesPerSecond` gives what is drawn frames of its own.
    public static func addOverlays(
        keys: KeyTrack = KeyTrack(), camera: Camera? = nil, drawings: DrawingTrack = DrawingTrack(), to url: URL, scale: CGFloat, framesPerSecond: Int, output: URL
    ) async throws {
        let asset = AVURLAsset(url: url)
        let size = try await details(url)
        let duration = try await asset.load(.duration)
        let movie = AVMutableComposition()
        try await movie.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: asset, at: .zero)
        guard let screen = movie.tracks(withMediaType: .video).first else { throw MovieFileError.unreadable }
        let face: CMPersistentTrackID? = if let camera { try await insert(camera, into: movie, upTo: duration) } else { nil }
        let overlays = MovieOverlays(
            keys: keys, keyPictures: pictures(of: keys, over: size, scale: scale), camera: camera?.track ?? CameraTrack(),
            drawings: DrawingPictures(drawings, scale: scale)
        )
        let composition = AVVideoComposition(configuration: .init(
            customVideoCompositorClass: MovieCompositor.self,
            frameDuration: CMTime(value: 1, timescale: CMTimeScale(framesPerSecond)),
            instructions: [FrameInstruction(
                timeRange: CMTimeRange(start: .zero, duration: duration), screen: screen.trackID, camera: face, painter: overlays
            )],
            renderSize: CGSize(width: size.width, height: size.height), sourceTrackIDForFrameTiming: kCMPersistentTrackID_Invalid
        ))
        try await export(movie, composition: composition, to: output)
    }

    /// Returns the new track, or nil when the camera stopped before the recording started.
    private static func insert(
        _ camera: Camera, into movie: AVMutableComposition, upTo end: CMTime
    ) async throws -> CMPersistentTrackID? {
        let asset = AVURLAsset(url: camera.url)
        guard let source = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let start = time(max(camera.lead, 0))
        let position = time(max(-camera.lead, 0))
        let length = try await CMTimeMinimum(asset.load(.duration) - start, end - position)
        guard length > .zero, let track = movie.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        try track.insertTimeRange(CMTimeRange(start: start, duration: length), of: source, at: position)
        return track.trackID
    }

    private static func pictures(of keys: KeyTrack, over size: Details, scale: CGFloat) -> [KeyTrack.Label: CIImage] {
        let renderer = KeyLabelRenderer(areaHeight: CGFloat(size.height) / scale, scale: scale)
        return keys.labels.reduce(into: [:]) { pictures, label in
            guard let image = renderer.image(of: label).map({ CIImage(cgImage: $0) }) else { return }
            pictures[label] = image.transformed(by: CGAffineTransform(
                translationX: ((CGFloat(size.width) - image.extent.width) / 2).rounded(), y: renderer.margin * scale
            ))
        }
    }

    /// An export in H.264 comes out smaller, without a word, when there are more pixels than this.
    private static func preset(for size: CGSize) -> String {
        max(size.width, size.height) <= 3840 && size.width * size.height <= 4096 * 2304
            ? AVAssetExportPresetHighestQuality : AVAssetExportPresetHEVCHighestQuality
    }

    /// Without a preset, everything is encoded again.
    private static func export(
        _ asset: AVAsset, preset: String? = nil, composition: AVVideoComposition? = nil,
        mix: AVAudioMix? = nil, to output: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        var size = composition?.renderSize ?? .zero
        if composition == nil, let track = try await asset.loadTracks(withMediaType: .video).first { size = try await track.load(.naturalSize) }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset ?? Self.preset(for: size)) else { throw MovieFileError.exportFailed }
        session.videoComposition = composition
        // Voices keep their pitch when a clip plays faster.
        session.audioTimePitchAlgorithm = .spectral
        // Without an end, changing the speed leaves up to an eighth of a second of silence after the last picture.
        session.timeRange = try await CMTimeRange(start: .zero, duration: asset.load(.duration))
        session.audioMix = mix
        session.shouldOptimizeForNetworkUse = true
        try? FileManager.default.removeItem(at: output)
        let states = session.states(updateInterval: 0.1)
        let reporting = Task {
            for await case let .exporting(done) in states { progress(done.fractionCompleted) }
        }
        defer { reporting.cancel() }
        try await session.export(to: output, as: .mp4)
    }

    static func generator(_ url: URL) -> AVAssetImageGenerator { generator(AVURLAsset(url: url)) }

    static func generator(_ movie: FinishedMovie) async throws -> AVAssetImageGenerator {
        let (asset, composition) = try await movie.assembled()
        let generator = generator(asset)
        generator.videoComposition = composition
        return generator
    }

    private static func generator(_ asset: AVAsset) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    static func time(_ seconds: TimeInterval) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
}
