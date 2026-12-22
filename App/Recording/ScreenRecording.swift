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
    var framesPerSecond = 30
}

enum RecordingTarget: Equatable {
    case area(PixelRect)
    case window(FrozenWindow)
}

/// Why a recording ended before the user stopped it.
enum RecordingInterruption: Equatable {
    case windowClosed, displayDisconnected, diskFull, stoppedBySystem
}

/// A recording in progress.
protocol ScreenRecording: AnyObject {
    /// Called once when the recording can't go on. `stop()` still returns what was recorded until then.
    var onInterruption: ((RecordingInterruption) -> Void)? { get set }
    func pause() async throws
    func resume() async throws
    /// Returns the movie once its file is complete.
    func stop() async throws -> URL
    func discard() async
}
