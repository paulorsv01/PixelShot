import Foundation
import PixelKit

/// What goes into a recording. Fixed once it starts, because changing a running stream ends the file.
struct RecordingOptions: Codable, Hashable {
    static let frameRates = [30, 60]

    var showsPointer = true
    var highlightsClicks = false
    var recordsSystemAudio = false
    /// The identifier of the microphone to record. Nil records none.
    var microphoneID: String?
    /// The identifier of the camera to show. Nil shows none.
    var cameraID: String?
    var framesPerSecond = 30
    /// Which keys show up in the video. Nil shows none.
    var shownKeys: ShownKeys?
}

enum ShownKeys: String, Codable, CaseIterable {
    /// Only what does something, such as ⌘C.
    case shortcuts
    /// What is typed, too.
    case all
}

enum RecordingTarget: Equatable {
    case area(PixelRect)
    case window(FrozenWindow)

    /// In pixels of the display.
    var frame: PixelRect {
        switch self {
        case let .area(rect): rect
        case let .window(window): window.frame
        }
    }
}

/// Why a recording ended before the user stopped it.
enum RecordingInterruption: Equatable {
    case windowClosed, displayDisconnected, diskFull, stoppedBySystem
}

/// A recording in progress.
protocol ScreenRecording: AnyObject {
    /// Called once when the recording ends by itself, and `stop()` still returns what was recorded until then. The reason is nil
    /// when the user stopped it with the button that macOS puts in the menu bar.
    var onEnd: ((RecordingInterruption?) -> Void)? { get set }
    func pause() async throws
    func resume() async throws
    /// Returns the movie once its file is complete.
    func stop() async throws -> URL
    func discard() async
}
