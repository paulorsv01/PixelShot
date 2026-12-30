import AppKit
import Carbon.HIToolbox
import PixelKit
import Testing
@testable import PixelShot

@MainActor struct RecordingSessionTests {
    private final class FakeRecording: ScreenRecording {
        var onEnd: ((RecordingInterruption?) -> Void)?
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
        Task { recording.onEnd?(.windowClosed) }
        #expect(try await session.result() != nil)
        #expect(session.interruption == .windowClosed)
    }

    @Test func `A recording that ended before anyone waited for it still returns the movie`() async throws {
        let recording = FakeRecording()
        let session = RecordingSession(recording)
        recording.onEnd?(.diskFull)
        #expect(try await session.result() != nil)
    }

    /// The button of macOS once closed the file while the app went on counting, with nothing being recorded.
    @Test(arguments: [true, false]) func `Stopping with the button of macOS ends the recording like any other`(isEarly: Bool) async throws {
        let recording = FakeRecording()
        let session = RecordingSession(recording)
        if isEarly { recording.onEnd?(nil) } else { Task { recording.onEnd?(nil) } }
        #expect(try await session.result() != nil)
        #expect(session.interruption == nil)
        #expect(recording.calls == ["stop"])
    }

    @Test func `The control steps aside for the pointer unless somebody needs it`() async throws {
        let control = CGRect(x: 100, y: 100, width: 420, height: 48), over = CGPoint(x: 200, y: 120), away = CGPoint(x: 200, y: 300)
        func stepsAside(_ pointer: CGPoint, isWanted: Bool = false, needsAttention: Bool = false) -> Bool {
            RecordingController.stepsAside(control, from: pointer, isWanted: isWanted, needsAttention: needsAttention)
        }
        #expect(stepsAside(over))
        #expect(!stepsAside(away))
        #expect(!stepsAside(over, isWanted: true))
        #expect(!stepsAside(over, needsAttention: true))

        let session = RecordingSession(FakeRecording())
        #expect(!session.needsAttention)
        session.isAskingToDiscard = true
        #expect(session.needsAttention)
        session.isAskingToDiscard = false
        try await session.togglePause()
        #expect(session.needsAttention)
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

@MainActor struct PointerRecorderTests {
    @Test func `The pointer is noted from the top-left of what is recorded, with its clicks and never while paused`() {
        var (point, clicks, area) = (CGPoint(x: 150, y: 260), UInt32(7), CGRect(x: 100, y: 200, width: 200, height: 100))
        let recorder = PointerRecorder(over: { area }, location: { point }, clickCount: { clicks })
        recorder.look(at: 0)
        clicks += 2
        recorder.look(at: nil)
        point = CGPoint(x: 300, y: 200)
        recorder.look(at: 1)
        clicks += 1
        recorder.look(at: 2)
        // The window moved and took the pointer's place with it.
        area.origin.x += 100
        recorder.look(at: 3)
        #expect(recorder.track.places.map(\.place) == [CGPoint(x: 0.25, y: 0.4), CGPoint(x: 1, y: 1), CGPoint(x: 0.5, y: 1)])
        #expect(recorder.track.clicks.map(\.time) == [2])
    }
}

@MainActor struct ShownKeysTests {
    private func press(
        _ code: Int, _ characters: String, _ flags: NSEvent.ModifierFlags = [], shown: ShownKeys, isRepeat: Bool = false
    ) -> KeyTrack.Press? {
        KeyMonitor.press(keyCode: UInt16(code), flags: flags, characters: characters, isRepeat: isRepeat, shown: shown)
    }

    @Test func `Shortcuts are shown with their modifiers in the order of macOS`() {
        #expect(press(kVK_ANSI_4, "$", [.command, .shift], shown: .shortcuts) == .keys(["⇧", "⌘", "4"]))
        #expect(press(kVK_LeftArrow, "\u{F702}", [.option, .numericPad, .function], shown: .shortcuts) == .keys(["⌥", "←"]))
        #expect(press(kVK_Escape, "\u{1B}", shown: .shortcuts) == .keys(["⎋"]))
    }

    /// Somebody who asked for shortcuts must not find a message or a password in the video.
    @Test func `What is typed stays out unless it was asked for`() {
        #expect(press(kVK_ANSI_A, "a", shown: .shortcuts) == nil)
        #expect(press(kVK_ANSI_A, "A", .shift, shown: .shortcuts) == nil)
        #expect(press(kVK_ANSI_E, "€", .option, shown: .shortcuts) == nil)
        #expect(press(kVK_Return, "\r", shown: .shortcuts) == nil)
        #expect(press(kVK_ANSI_A, "a", shown: .all) == .text("a"))
        #expect(press(kVK_ANSI_E, "€", .option, shown: .all) == .text("€"))
        #expect(press(kVK_Delete, "\u{7F}", shown: .all) == .erase)
        #expect(press(kVK_Return, "\r", shown: .all) == .keys(["↩"]))
    }

    @Test func `Holding a shortcut and stopping the recording show nothing`() {
        #expect(press(kVK_ANSI_Z, "z", .command, shown: .all, isRepeat: true) == nil)
        #expect(press(kVK_Escape, "\u{1B}", [.command, .control], shown: .all) == nil)
    }
}

@MainActor struct PreferencesTests {
    /// The choices of an earlier version don't know about newer ones, and must not be lost because of that.
    @Test func `Choices from before the keys are kept`() throws {
        let saved = Data(#"{"showsPointer":false,"highlightsClicks":true,"recordsSystemAudio":true,"framesPerSecond":60}"#.utf8)
        let options = try JSONDecoder().decode(RecordingOptions.self, from: saved)
        #expect(options.framesPerSecond == 60)
        #expect(options.shownKeys == nil)
        #expect(options.cameraID == nil)
    }

    @Test(arguments: [ShortcutSet.macOS, .separate]) func `No two actions start with the same shortcut`(set: ShortcutSet) {
        #expect(Set(set.shortcuts.values).count == GlobalAction.allCases.count)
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
