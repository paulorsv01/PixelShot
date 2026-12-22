import Foundation
import PixelKit
import Testing
@testable import PixelShot

@MainActor struct RecordingSessionTests {
    private final class FakeRecording: ScreenRecording {
        var onInterruption: ((RecordingInterruption) -> Void)?
        var calls: [String] = []
        func pause() async throws { calls.append("pause") }
        func resume() async throws { calls.append("resume") }
        func stop() async throws -> URL {
            calls.append("stop")
            return URL(filePath: "/movie.mp4")
        }
        func discard() async { calls.append("discard") }
    }

    @Test func `Stopping returns the movie`() async throws {
        let recording = FakeRecording()
        let session = RecordingSession(recording)
        Task { session.stop() }
        #expect(try await session.result() == URL(filePath: "/movie.mp4"))
        #expect(recording.calls == ["stop"])
    }

    @Test func `Discarding returns nothing and deletes the files`() async throws {
        let recording = FakeRecording()
        let session = RecordingSession(recording)
        Task { session.discard() }
        #expect(try await session.result() == nil)
        #expect(recording.calls == ["discard"])
    }

    @Test func `A window that closes ends the recording and keeps the movie`() async throws {
        let recording = FakeRecording()
        let session = RecordingSession(recording)
        Task { recording.onInterruption?(.windowClosed) }
        #expect(try await session.result() != nil)
        #expect(session.interruption == .windowClosed)
    }

    @Test func `A recording that ended before anyone waited for it still returns the movie`() async throws {
        let recording = FakeRecording()
        let session = RecordingSession(recording)
        recording.onInterruption?(.diskFull)
        #expect(try await session.result() != nil)
    }

    @Test func `The clock stands still while paused`() async throws {
        let session = RecordingSession(FakeRecording())
        try await session.togglePause()
        let paused = session.elapsed
        try await Task.sleep(for: .milliseconds(30))
        #expect(session.elapsed == paused)
        try await session.togglePause()
        try await Task.sleep(for: .milliseconds(30))
        #expect(session.elapsed > paused)
    }
}

@MainActor struct PreferencesTests {
    @Test func `No two actions start with the same shortcut`() {
        let shortcuts = GlobalAction.allCases.compactMap(\.defaultShortcut)
        #expect(Set(shortcuts).count == GlobalAction.allCases.count)
    }

    @Test func `Recording choices survive a restart`() {
        let suite = UUID().uuidString
        let preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        preferences.recording.framesPerSecond = 60
        preferences.recording.recordsSystemAudio = true
        preferences.gif.maxPixels = 480
        let reopened = Preferences(defaults: UserDefaults(suiteName: suite)!)
        #expect(reopened.recording == preferences.recording)
        #expect(reopened.gif == preferences.gif)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}
