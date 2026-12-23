import AppKit
import PixelKit

/// Puts the frozen screens on top of everything and waits for the user to decide.
final class StageController {
    private let preferences: Preferences
    private var panels: [StagePanel] = []
    private(set) var model: StageModel?
    /// Whether something was measured the last time.
    private(set) var hasMeasured = false

    private let copy: (String) -> Void
    let makeCamera: StageCamera.Make
    private var camera: StageCamera?
    private var isAsking = false

    init(preferences: Preferences, copy: @escaping (String) -> Void, makeCamera: @escaping StageCamera.Make) {
        self.preferences = preferences
        self.copy = copy
        self.makeCamera = makeCamera
    }

    var isOpen: Bool { model != nil }

    /// The first glass of an app takes macOS over a tenth of a second. This one is drawn where nobody sees it, so that it is
    /// not the first shortcut that waits for it.
    func warmUp() {
        guard !isOpen, let screen = NSScreen.main, let image = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage() else { return }
        let display = FrozenDisplay(id: screen.displayID, frame: screen.frame, scale: 1, image: image, windows: [])
        let panel = StagePanel(frame: display.frame)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.contentView = StageView(display: display, model: StageModel(displays: [display], mode: .area), preferences: preferences)
        panel.orderBack(nil)
        panel.displayIfNeeded()
        CATransaction.flush()
        panel.orderOut(nil)
    }

    func run(
        _ displays: [FrozenDisplay], mode: StageModel.Mode, medium: StageModel.Medium = .photo,
        request: StageModel.Request? = nil
    ) async -> StageModel.Outcome {
        let model = StageModel(displays: displays, mode: mode, medium: medium, request: request)
        model.onCopy = copy
        model.chosenShape = { [preferences] in preferences.areaShape }
        model.sensitivity = preferences.edgeSensitivity
        model.onSensitivity = { [preferences] in preferences.edgeSensitivity = $0 }
        model.ask = { [weak self] in await self?.ask(for: $0) ?? false }
        self.model = model
        panels = displays.map { display in
            let panel = StagePanel(frame: display.frame)
            let view = StageView(display: display, model: model, preferences: preferences)
            panel.contentView = view
            panel.initialFirstResponder = view
            panel.orderFrontRegardless()
            return panel
        }
        focusPanelUnderPointer(displays, model: model)
        closeCamera()
        camera = StageCamera(model: model, preferences: preferences, make: makeCamera) { [weak self] id in
            zip(displays, self?.panels ?? []).first { $0.0.id == id }?.1.contentView as? StageView
        }
        let preparation = Task { await model.prepare() }
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                model.onOutcome = { outcome in
                    // Only the first decision counts; a continuation can't be resumed twice.
                    model.onOutcome = nil
                    continuation.resume(returning: outcome)
                }
                if Task.isCancelled { cancel() }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
        preparation.cancel()
        hasMeasured = model.layers.values.contains { !$0.isEmpty }
        if case .record = outcome { camera?.leaveStage() } else { closeCamera() }
        close()
        return outcome
    }

    func cancel() { model?.onOutcome?(.cancelled) }

    /// The camera that was already on when the recording was started.
    func takeCamera() async -> CameraBubble? {
        defer { camera = nil }
        return await camera?.take()
    }

    func closeCamera() {
        camera?.close()
        camera = nil
    }

    /// macOS asks in a window of its own, which the frozen screen would cover.
    private func ask(for access: RecordingAccess) async -> Bool {
        guard !access.isGranted else { return true }
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        let app = NSWorkspace.shared.frontmostApplication, keyPanel = panels.first(where: \.isKeyWindow) ?? panels.first
        panels.forEach { $0.level = .normal }
        let answer = await access.ask()
        // The option stays on for the next time, when it can be used.
        if answer == .openedSettings { cancel() }
        guard isOpen, answer != .openedSettings else { return answer != .refused }
        panels.forEach { $0.level = .screenSaver }
        // Whatever gets recorded has to be in front again.
        if let app, app != .current, NSApp.isActive {
            NSApp.yieldActivation(to: app)
            app.activate()
        }
        keyPanel?.makeKeyAndOrderFront(nil)
        return answer == .granted
    }

    private func close() {
        panels.forEach { $0.orderOut(nil) }
        panels = []
        model = nil
    }

    private func focusPanelUnderPointer(_ displays: [FrozenDisplay], model: StageModel) {
        let mouse = NSEvent.mouseLocation
        let index = displays.firstIndex { NSMouseInRect(mouse, $0.frame, false) } ?? 0
        guard panels.indices.contains(index) else { return }
        let display = displays[index]
        panels[index].makeKeyAndOrderFront(nil)
        model.pointerMoved(
            to: CGPoint(x: (mouse.x - display.frame.minX) * display.scale, y: (display.frame.maxY - mouse.y) * display.scale),
            on: display.id
        )
    }
}

/// Takes the keyboard without activating the app, so the window being captured stays in front.
private final class StagePanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        hasShadow = false
        acceptsMouseMovedEvents = true
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }

    /// The default keeps windows below the menu bar, which would shift the frozen image.
    override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect { frameRect }
}
