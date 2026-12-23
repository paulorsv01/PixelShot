import Foundation
import Observation
import PixelKit

/// What the user can change. Every property writes straight through to `UserDefaults`.
@Observable
final class Preferences {
    enum ThumbnailTime: Int, CaseIterable {
        case hidden = -1, forever = 0, short = 5, medium = 10, long = 30

        var seconds: TimeInterval? { rawValue > 0 ? TimeInterval(rawValue) : nil }
    }

    enum Corner: String, CaseIterable {
        case left, right
    }

    @ObservationIgnored private let defaults: UserDefaults

    var accent: Accent {
        didSet {
            defaults.set(accent.rawValue, forKey: Key.accent)
            Accent.current = accent
        }
    }
    var thumbnailTime: ThumbnailTime { didSet { defaults.set(thumbnailTime.rawValue, forKey: Key.thumbnailTime) } }
    var thumbnailCorner: Corner { didSet { defaults.set(thumbnailCorner.rawValue, forKey: Key.thumbnailCorner) } }
    /// Seconds between choosing what to capture and capturing it. Zero uses the frozen picture.
    var delay: Int { didSet { defaults.set(delay, forKey: Key.delay) } }
    static let delays = [0, 5, 10]
    var areaShape: AreaShape { didSet { defaults.set(try? JSONEncoder().encode(areaShape), forKey: Key.areaShape) } }
    /// Only where nobody has to point at something on the frozen picture: the whole screen and after a delay.
    var showsPointer: Bool { didSet { defaults.set(showsPointer, forKey: Key.showsPointer) } }
    /// Left out of pictures and recordings.
    var hiddenClutter: ScreenClutter { didSet { defaults.set(hiddenClutter.rawValue, forKey: Key.hiddenClutter) } }
    var recording: RecordingOptions { didSet { defaults.set(try? JSONEncoder().encode(recording), forKey: Key.recording) } }
    /// How the camera was left the last time.
    var cameraLook: CameraLook { didSet { defaults.set(try? JSONEncoder().encode(cameraLook), forKey: Key.cameraLook) } }
    /// What was spoken last, as a BCP 47 tag. Nil is the language of the Mac.
    var captionLanguage: String? { didSet { defaults.set(captionLanguage, forKey: Key.captionLanguage) } }
    /// The longest side of a movie that leaves the app. Nil is as large as it was recorded.
    var movieMaxPixels: Int? { didSet { defaults.set(movieMaxPixels, forKey: Key.movieMaxPixels) } }
    var gif: GIFFile.Options { didSet { defaults.set(try? JSONEncoder().encode(gif), forKey: Key.gif) } }
    /// Which edges stop a measurement, wherever something is measured.
    var edgeSensitivity: EdgeDetector.Sensitivity { didSet { defaults.set(edgeSensitivity.rawValue, forKey: Key.edgeSensitivity) } }
    /// What the editor draws with, as it was left the last time.
    var annotationStyle: Layer.Style { didSet { defaults.set(try? JSONEncoder().encode(annotationStyle), forKey: Key.annotationStyle) } }
    var savesAutomatically: Bool { didSet { defaults.set(savesAutomatically, forKey: Key.savesAutomatically) } }
    var copiesAutomatically: Bool { didSet { defaults.set(copiesAutomatically, forKey: Key.copiesAutomatically) } }
    /// The sandbox only opens folders that people chose, and forgets them when the app quits. The bookmark remembers it.
    var exportFolder: URL {
        didSet {
            defaults.set(exportFolder.path(percentEncoded: false), forKey: Key.exportFolder)
            _ = exportFolder.startAccessingSecurityScopedResource()
            defaults.set(try? exportFolder.bookmarkData(options: .withSecurityScope), forKey: Key.exportBookmark)
        }
    }
    /// The files that finished pictures become.
    var picture: PictureOptions { didSet { defaults.set(try? JSONEncoder().encode(picture), forKey: Key.picture) } }
    var fileName: FileNamePattern { didSet { defaults.set(fileName.text, forKey: Key.fileName) } }
    /// Zero keeps captures until the space limit is reached.
    var historyDays: Int { didSet { defaults.set(historyDays, forKey: Key.historyDays) } }
    var historyGigabytes: Int { didSet { defaults.set(historyGigabytes, forKey: Key.historyGigabytes) } }
    var recordingGigabytes: Int { didSet { defaults.set(recordingGigabytes, forKey: Key.recordingGigabytes) } }
    /// Reads what is written on the captures, to find them by it.
    var readsText: Bool { didSet { defaults.set(readsText, forKey: Key.readsText) } }
    /// The versions of macOS and of the app that already prepared the reader.
    var preparedReader: String? { didSet { defaults.set(preparedReader, forKey: Key.preparedReader) } }
    /// Who looks for private data on a picture.
    enum PrivacyMode: String, CaseIterable {
        /// Rules, for what has a shape of its own.
        case basic
        /// The rules and then Apple Intelligence, where there is one.
        case smart
    }
    var privacyMode: PrivacyMode { didSet { defaults.set(privacyMode.rawValue, forKey: Key.privacyMode) } }
    /// Covers with a black bar instead of a mosaic.
    var redactionLook: Layer.RedactionLook { didSet { defaults.set(redactionLook.rawValue, forKey: Key.redactionLook) } }
    /// Whether the command line can ask for anything. Off until somebody wants it, because it opens a door to other programs.
    var answersCommands: Bool { didSet { defaults.set(answersCommands, forKey: Key.answersCommands) } }
    /// Bundle identifiers of apps whose windows commands may capture without asking.
    var unattendedApps: [String] { didSet { defaults.set(unattendedApps, forKey: Key.unattendedApps) } }
    /// Empty until the user chooses some, because they could take over the ones of macOS or of another app.
    var shortcuts: [GlobalAction: Shortcut] { didSet { saveShortcuts() } }
    /// Where the introduction goes on when the app opens again. Nil once it is over.
    var introductionStep: Int? { didSet { defaults.set(introductionStep ?? -1, forKey: Key.introductionStep) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.thumbnailTime: ThumbnailTime.medium.rawValue,
            Key.copiesAutomatically: true,
            Key.readsText: true,
            Key.historyDays: 30,
            Key.historyGigabytes: 5,
            Key.recordingGigabytes: 20,
        ])
        accent = defaults.string(forKey: Key.accent).flatMap(Accent.init) ?? .yellow
        thumbnailTime = ThumbnailTime(rawValue: defaults.integer(forKey: Key.thumbnailTime)) ?? .medium
        thumbnailCorner = defaults.string(forKey: Key.thumbnailCorner).flatMap(Corner.init) ?? .left
        delay = defaults.integer(forKey: Key.delay)
        areaShape = defaults.data(forKey: Key.areaShape)
            .flatMap { try? JSONDecoder().decode(AreaShape.self, from: $0) } ?? AreaShape()
        showsPointer = defaults.bool(forKey: Key.showsPointer)
        hiddenClutter = ScreenClutter(rawValue: defaults.integer(forKey: Key.hiddenClutter))
        recording = defaults.data(forKey: Key.recording)
            .flatMap { try? JSONDecoder().decode(RecordingOptions.self, from: $0) } ?? RecordingOptions()
        cameraLook = defaults.data(forKey: Key.cameraLook)
            .flatMap { try? JSONDecoder().decode(CameraLook.self, from: $0) } ?? CameraLook()
        captionLanguage = defaults.string(forKey: Key.captionLanguage)
        movieMaxPixels = defaults.object(forKey: Key.movieMaxPixels) as? Int
        gif = defaults.data(forKey: Key.gif)
            .flatMap { try? JSONDecoder().decode(GIFFile.Options.self, from: $0) } ?? GIFFile.Options()
        edgeSensitivity = defaults.string(forKey: Key.edgeSensitivity).flatMap(EdgeDetector.Sensitivity.init) ?? .medium
        annotationStyle = defaults.data(forKey: Key.annotationStyle)
            .flatMap { try? JSONDecoder().decode(Layer.Style.self, from: $0) } ?? Layer.Style()
        savesAutomatically = defaults.bool(forKey: Key.savesAutomatically)
        copiesAutomatically = defaults.bool(forKey: Key.copiesAutomatically)
        exportFolder = Self.chosenFolder(defaults)
            ?? AppFolder.home.appending(path: "Pictures/PixelShot", directoryHint: .isDirectory)
        picture = defaults.data(forKey: Key.picture)
            .flatMap { try? JSONDecoder().decode(PictureOptions.self, from: $0) } ?? PictureOptions()
        fileName = defaults.string(forKey: Key.fileName).map(FileNamePattern.init) ?? .standard
        historyDays = defaults.integer(forKey: Key.historyDays)
        historyGigabytes = defaults.integer(forKey: Key.historyGigabytes)
        recordingGigabytes = defaults.integer(forKey: Key.recordingGigabytes)
        readsText = defaults.bool(forKey: Key.readsText)
        preparedReader = defaults.string(forKey: Key.preparedReader)
        privacyMode = defaults.string(forKey: Key.privacyMode).flatMap(PrivacyMode.init) ?? .smart
        redactionLook = defaults.string(forKey: Key.redactionLook).flatMap(Layer.RedactionLook.init) ?? .pixelated
        unattendedApps = defaults.stringArray(forKey: Key.unattendedApps) ?? []
        // Whoever chose apps for commands had them on before this could be turned off.
        answersCommands = defaults.object(forKey: Key.answersCommands) as? Bool ?? (defaults.stringArray(forKey: Key.unattendedApps)?.isEmpty == false)
        let saved = defaults.data(forKey: Key.shortcuts).flatMap { try? JSONDecoder().decode([String: Shortcut?].self, from: $0) }
        shortcuts = (saved ?? [:]).reduce(into: [:]) { result, entry in
            if let action = GlobalAction(rawValue: entry.key), let shortcut = entry.value { result[action] = shortcut }
        }
        let step = defaults.integer(forKey: Key.introductionStep)
        introductionStep = step < 0 ? nil : step
        Accent.current = accent
    }

    var retention: RetentionPolicy {
        RetentionPolicy(
            maxAge: historyDays > 0 ? TimeInterval(historyDays) * 86_400 : nil,
            maxBytes: historyGigabytes * 1_000_000_000,
            maxRecordingBytes: recordingGigabytes * 1_000_000_000
        )
    }

    private static func chosenFolder(_ defaults: UserDefaults) -> URL? {
        var isStale = false
        if let bookmark = defaults.data(forKey: Key.exportBookmark),
           let folder = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale),
           folder.startAccessingSecurityScopedResource() { return folder }
        return defaults.string(forKey: Key.exportFolder).map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    private func saveShortcuts() {
        let all = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })
        defaults.set(try? JSONEncoder().encode(all), forKey: Key.shortcuts)
    }

    private enum Key {
        static let accent = "accent"
        static let thumbnailTime = "thumbnailTime"
        static let thumbnailCorner = "thumbnailCorner"
        static let delay = "delay"
        static let areaShape = "areaShape"
        static let showsPointer = "showsPointer"
        static let hiddenClutter = "hiddenClutter"
        static let recording = "recording"
        static let cameraLook = "cameraLook"
        static let captionLanguage = "captionLanguage"
        static let movieMaxPixels = "movieMaxPixels"
        static let gif = "gif"
        static let edgeSensitivity = "edgeSensitivity"
        static let annotationStyle = "annotationStyle"
        static let savesAutomatically = "savesAutomatically"
        static let copiesAutomatically = "copiesAutomatically"
        static let exportFolder = "exportFolder"
        static let exportBookmark = "exportBookmark"
        static let picture = "picture"
        static let fileName = "fileName"
        static let historyDays = "historyDays"
        static let historyGigabytes = "historyGigabytes"
        static let recordingGigabytes = "recordingGigabytes"
        static let readsText = "readsText"
        static let preparedReader = "preparedReader"
        static let privacyMode = "privacyMode"
        static let redactionLook = "redactionLook"
        static let answersCommands = "answersCommands"
        static let unattendedApps = "unattendedApps"
        static let shortcuts = "shortcuts"
        static let introductionStep = "introductionStep"
    }
}
