import AppKit
import Observation
import PixelKit
import SwiftUI

/// A recording as its control shows it: running, paused or being written to disk.
@Observable
final class RecordingSession {
    enum State: Equatable {
        case recording, paused, finishing
    }

    private(set) var state = State.recording
    private(set) var interruption: RecordingInterruption?
    /// Discarding deletes the movie for good, so the control asks first.
    var isAskingToDiscard = false
    /// What was recorded before the last pause.
    private var recorded: Duration = .zero
    private var resumedAt = ContinuousClock.now
    /// Set while the recorder is switching, so that two quick clicks don't start two switches.
    @ObservationIgnored private var isSwitching = false
    @ObservationIgnored private var hasEnded = false
    @ObservationIgnored private let recording: any ScreenRecording
    /// Nil without a camera.
    let camera: CameraBubble?
    @ObservationIgnored private var decision: CheckedContinuation<Bool, Never>?

    init(_ recording: any ScreenRecording, camera: CameraBubble? = nil) {
        self.recording = recording
        self.camera = camera
        recording.onEnd = { [weak self] reason in
            self?.interruption = reason
            self?.hasEnded = true
            self?.decide(keeps: true)
        }
    }

    /// Whether its control waits for an answer or has something to say, and can't step aside.
    var needsAttention: Bool { state == .paused || isAskingToDiscard || interruption != nil }

    var elapsed: Duration { state == .recording ? recorded + resumedAt.duration(to: .now) : recorded }

    func togglePause() async throws {
        guard !isSwitching, state != .finishing else { return }
        isSwitching = true
        defer { isSwitching = false }
        if state == .recording {
            hold(.paused)
            camera?.pause()
            try await recording.pause()
        } else {
            try await recording.resume()
            camera?.resume()
            resumedAt = .now
            state = .recording
        }
    }

    func stop() { decide(keeps: true) }
    func discard() { decide(keeps: false) }

    /// Returns the movie when the recording ends, or nil when the user throws it away.
    func result() async throws -> URL? {
        // It can already have ended by itself.
        let keeps = hasEnded ? true : await withCheckedContinuation { decision = $0 }
        hold(.finishing)
        guard keeps else {
            await recording.discard()
            return nil
        }
        return try await recording.stop()
    }

    private func hold(_ state: State) {
        recorded = elapsed
        self.state = state
    }

    private func decide(keeps: Bool) {
        decision?.resume(returning: keeps)
        decision = nil
    }
}

/// Shows that something is being recorded and how to stop it: a control on the screen and an outline around an area, which are
/// never part of the video. macOS adds a button of its own to the menu bar for whoever records, so there is no second one.
@Observable
final class RecordingController {
    private(set) var session: RecordingSession?
    private(set) var drawing: ScreenDrawing?
    @ObservationIgnored private var steppingAside: Task<Void, Never>?
    /// What to draw with, while somebody does.
    @ObservationIgnored private var tools: FloatingPanel?
    @ObservationIgnored private let present: (any Error) -> Void

    init(present: @escaping (any Error) -> Void) {
        self.present = present
    }

    var isRunning: Bool { session != nil }

    func run(
        _ recording: any ScreenRecording, target: RecordingTarget, on display: FrozenDisplay, options: RecordingOptions, keys: KeyOverlay? = nil,
        camera: CameraBubble? = nil, pointer: PointerRecorder? = nil, drawing: ScreenDrawing? = nil, drawingKeys: String? = nil
    ) async throws -> URL? {
        let session = RecordingSession(recording, camera: camera)
        self.session = session
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Recording the screen"
        )
        var outline: FloatingPanel?
        var area = display.visibleFrame
        if case let .area(rect) = target, rect != display.bounds {
            area = display.screenRect(rect)
            outline = FloatingPanel.outline(area)
        }
        let control = FloatingPanel(
            frame: FloatingPanel.frame(of: RecordingControl.size(hasCamera: camera != nil), under: area, in: display.visibleFrame),
            content: RecordingControl(session: session, drawing: drawing, drawingKeys: drawingKeys, togglePause: togglePause)
        )
        control.isMovableByWindowBackground = true
        outline?.orderFrontRegardless()
        control.orderFrontRegardless()
        stepAside(control, during: session)
        camera?.start { session.elapsed / .seconds(1) }
        let clock = { session.state == .recording ? session.elapsed / .seconds(1) : nil }
        // The keys of the tools are for who draws, and not for who watches.
        keys?.start { [weak drawing] in drawing?.isActive == true ? nil : clock() }
        self.drawing = drawing
        drawing?.onToggle = { [weak self, weak control] isActive in
            if let control { self?.showTools(isActive, next: control, avoiding: area, in: display.visibleFrame) }
        }
        if case .window = target { drawing?.start { session.elapsed / .seconds(1) } }
        pointer?.start(clock: clock)
        defer {
            drawing?.close()
            self.drawing = nil
            pointer?.stop()
            keys?.close()
            camera?.close()
            ProcessInfo.processInfo.endActivity(activity)
            steppingAside?.cancel()
            outline?.orderOut(nil)
            self.session = nil
            close(control, after: session.interruption)
        }
        let movie = try await session.result()
        drawing?.close()
        guard let movie, case .window = target else { return movie }
        keys?.stop()
        let track = keys?.track ?? KeyTrack()
        let face = await camera?.finishedMovie()
        let drawings = drawing?.track ?? DrawingTrack()
        guard face != nil || !track.isEmpty || !drawings.isEmpty else { return movie }
        do {
            let output = movie.deletingLastPathComponent().appending(path: "finished.mp4")
            try await MovieFile.addOverlays(
                keys: track, camera: face, drawings: drawings, to: movie, scale: display.scale, framesPerSecond: options.framesPerSecond,
                output: output
            )
            return output
        } catch {
            // A recording without its keys, its camera and its drawings is still worth keeping.
            present(error)
            return movie
        }
    }

    func stop() { session?.stop() }

    /// Draws over what is being recorded, or gives the pointer and the keyboard back to the app.
    func toggleDrawing() {
        guard let session, session.state != .finishing, session.interruption == nil else { return }
        drawing?.toggle()
    }

    private func showTools(_ isShown: Bool, next control: NSWindow, avoiding area: CGRect, in screen: CGRect) {
        if let tools {
            control.removeChildWindow(tools)
            tools.orderOut(nil)
        }
        tools = nil
        guard isShown, let drawing else { return }
        let panel = FloatingPanel(
            frame: FloatingPanel.frame(of: DrawingBar.size, nextTo: control.frame, avoiding: area, in: screen), content: DrawingBar(drawing: drawing)
        )
        // Goes along when the control is dragged somewhere else.
        control.addChildWindow(panel, ordered: .above)
        tools = panel
    }

    func togglePause() {
        Task {
            do { try await session?.togglePause() } catch { present(error) }
        }
    }

    /// An ending nobody asked for stays explained on screen for a while.
    private func close(_ control: FloatingPanel, after interruption: RecordingInterruption?) {
        guard interruption != nil else { return control.orderOut(nil) }
        control.stepAside(false)
        Task {
            try? await Task.sleep(for: .seconds(6))
            control.orderOut(nil)
        }
    }

    // MARK: - Out of the way

    /// The control often lies over what is being shown. It only looks where the pointer is, because a panel that lets clicks
    /// through hears nothing of it anymore.
    private func stepAside(_ control: FloatingPanel, during session: RecordingSession) {
        steppingAside = Task { [weak self] in
            while !Task.isCancelled {
                // A button that is down belongs to whatever it went down on, such as the control being dragged.
                if NSEvent.pressedMouseButtons == 0 {
                    control.stepAside(Self.stepsAside(
                        control.frame, from: NSEvent.mouseLocation, isWanted: NSEvent.modifierFlags.contains(.option),
                        needsAttention: session.needsAttention || self?.drawing?.isActive == true
                    ))
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    /// `isWanted` while ⌥ is held, which is how the pointer still gets to its buttons.
    static func stepsAside(_ control: CGRect, from pointer: CGPoint, isWanted: Bool, needsAttention: Bool) -> Bool {
        !isWanted && !needsAttention && control.contains(pointer)
    }
}

struct RecordingControl: View {
    static func size(hasCamera: Bool) -> CGSize { CGSize(width: hasCamera ? 460 : 420, height: GlassBar.floatingHeight) }
    let session: RecordingSession
    var drawing: ScreenDrawing?
    var drawingKeys: String?
    let togglePause: () -> Void

    var body: some View {
        FloatingBar {
            if let interruption = session.interruption {
                Label(message(interruption), systemImage: "exclamationmark.triangle.fill").font(.itemTitle)
                Spacer(minLength: 0)
            } else if session.isAskingToDiscard {
                Text("Discard this recording?").font(.itemTitle).lineLimit(1)
                Spacer(minLength: 0)
                Button("Keep") { session.isAskingToDiscard = false }.buttonStyle(PillButtonStyle()).pointerOnly()
            } else {
                indicator
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    Text(verbatim: session.elapsed.clock).font(.readout)
                }
                Spacer(minLength: 0)
                Group {
                    if let drawing {
                        Button("Draw and Measure", systemImage: "pencil.and.ruler", action: drawing.toggle)
                            .background(.primary.opacity(drawing.isActive ? 0.18 : 0), in: .capsule)
                            .help(Text(verbatim: [String(localized: "Draw and Measure"), drawingKeys.map { "(\($0))" }].compactMap(\.self).joined(separator: " ")))
                            .accessibilityAddTraits(drawing.isActive ? .isSelected : [])
                    }
                    if let camera = session.camera, camera.isConnected {
                        Button(
                            camera.isShown ? "Hide Camera" : "Show Camera", systemImage: camera.isShown ? "video.fill" : "video.slash.fill",
                            action: camera.toggleShown
                        )
                        .contentTransition(.symbolEffect(.replace))
                        .help(camera.isShown ? "Hide Camera" : "Show Camera")
                    }
                    Button(
                        session.state == .paused ? "Resume" : "Pause", systemImage: session.state == .paused ? "play.fill" : "pause.fill",
                        action: togglePause
                    )
                    .contentTransition(.symbolEffect(.replace))
                    .help(session.state == .paused ? "Resume" : "Pause")
                    Button("Discard", systemImage: "trash") { session.isAskingToDiscard = true }.help("Discard")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(PillButtonStyle(isQuiet: true))
                .pointerOnly()
            }
        } action: {
            if session.isAskingToDiscard, session.interruption == nil {
                Button("Discard", role: .destructive) { session.discard() }
                    .buttonStyle(GlassButtonStyle(tint: .danger, height: GlassBar.floatingHeight))
                    .pointerOnly()
            } else if session.interruption == nil {
                Button("Stop", systemImage: "stop.fill") { session.stop() }
                    .buttonStyle(GlassButtonStyle(tint: .accent, height: GlassBar.floatingHeight))
                    .pointerOnly()
            }
        }
        .animation(.snappy(duration: 0.25), value: session.isAskingToDiscard)
        .animation(.snappy(duration: 0.25), value: session.interruption)
        .disabled(session.state == .finishing)
        .frame(width: size.width, height: size.height)
    }

    private var size: CGSize { Self.size(hasCamera: session.camera != nil) }

    @ViewBuilder private var indicator: some View {
        if session.state == .finishing {
            ProgressView().controlSize(.small)
        } else {
            Circle()
                .fill(session.state == .paused ? AnyShapeStyle(.primary.opacity(0.4)) : AnyShapeStyle(.red))
                .frame(width: 10, height: 10)
                .accessibilityLabel(session.state == .paused ? "Paused" : "Recording")
        }
    }

    private func message(_ interruption: RecordingInterruption) -> LocalizedStringKey {
        switch interruption {
        case .windowClosed: "Stopped: the window was closed"
        case .displayDisconnected: "Stopped: the display is gone"
        case .diskFull: "Stopped: the disk is almost full"
        case .stoppedBySystem: "Stopped by macOS"
        }
    }
}
