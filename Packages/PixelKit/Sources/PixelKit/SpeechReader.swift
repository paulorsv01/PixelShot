import AVFoundation
import Speech

/// Writes down what is said in a recording. All of it happens on this Mac, with the models that macOS uses for dictation.
public enum SpeechReader {
    /// A piece of what was said, with the spaces around it as they are written in that language.
    public struct Word: Hashable, Sendable {
        public let text: String
        public let start: TimeInterval
        public let end: TimeInterval

        public init(_ text: String, start: TimeInterval, end: TimeInterval) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    public static var isAvailable: Bool { SpeechTranscriber.isAvailable }
    public static func languages() async -> [Locale] { await SpeechTranscriber.supportedLocales }

    public static func hasSound(_ movie: URL) async -> Bool {
        await (try? AVURLAsset(url: movie).loadTracks(withMediaType: .audio))?.isEmpty == false
    }

    /// The first time that a language is used, macOS may have to download its model.
    public static func words(in movie: URL, language: Locale) async throws -> [Word] {
        let transcriber = SpeechTranscriber(locale: language, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        try await prepare(transcriber, for: language)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw SpeechReaderError.unavailable }
        let sound = try await Sound(movie, format: format)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let words = transcriber.results.reduce(into: [Word]()) { words, result in
            for run in result.text.runs {
                guard let range = run.audioTimeRange else { continue }
                words.append(Word(String(result.text[run.range].characters), start: range.start.seconds, end: range.end.seconds))
            }
        }
        do {
            let end = try await analyzer.analyzeSequence(sound)
            if let end { try await analyzer.finalizeAndFinish(through: end) } else { await analyzer.cancelAndFinishNow() }
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
        return try await words
    }

    private static func prepare(_ transcriber: SpeechTranscriber, for language: Locale) async throws {
        // An app can hold on to a few languages only, so the one that was used first makes room.
        let reserved = await AssetInventory.reservedLocales
        if !reserved.contains(where: { $0.identifier(.bcp47) == language.identifier(.bcp47) }) {
            if reserved.count >= AssetInventory.maximumReservedLocales, let oldest = reserved.first {
                await AssetInventory.release(reservedLocale: oldest)
            }
            try await AssetInventory.reserve(locale: language)
        }
        try await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
    }
}

public enum SpeechReaderError: LocalizedError {
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "This Mac can't write down what is said in this language.")
        }
    }
}

/// Everything that can be heard in a movie, piece by piece, in the format that somebody asked for.
private struct Sound: AsyncSequence {
    private let source: Source
    private let format: AVAudioFormat

    /// Reading belongs to whoever goes through it, which is a single task.
    fileprivate final class Source: @unchecked Sendable {
        let reader: AVAssetReader
        let output: AVAssetReaderAudioMixOutput

        init(reader: AVAssetReader, output: AVAssetReaderAudioMixOutput) {
            self.reader = reader
            self.output = output
        }
    }

    init(_ movie: URL, format: AVAudioFormat) async throws {
        let asset = AVURLAsset(url: movie)
        // The microphone and the Mac are recorded apart.
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw MovieFileError.unreadable }
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: format.settings)
        let reader = try AVAssetReader(asset: asset)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MovieFileError.unreadable }
        source = Source(reader: reader, output: output)
        self.format = format
    }

    func makeAsyncIterator() -> Iterator { Iterator(source: source, format: format) }

    struct Iterator: AsyncIteratorProtocol {
        fileprivate let source: Source
        fileprivate let format: AVAudioFormat

        mutating func next() async throws -> AnalyzerInput? {
            try Task.checkCancellation()
            guard let sample = source.output.copyNextSampleBuffer() else {
                if source.reader.status == .failed { throw source.reader.error ?? MovieFileError.unreadable }
                return nil
            }
            let count = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Swift.max(count, 1)) else { throw MovieFileError.unreadable }
            buffer.frameLength = count
            CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList)
            return AnalyzerInput(buffer: buffer, bufferStartTime: CMSampleBufferGetPresentationTimeStamp(sample))
        }
    }
}
