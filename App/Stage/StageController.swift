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

    init(preferences: Preferences, copy: @escaping (String) -> Void) {
        self.preferences = preferences
        self.copy = copy
    }

    var isOpen: Bool { model != nil }

    func run(
        _ displays: [FrozenDisplay], mode: StageModel.Mode, medium: StageModel.Medium = .photo,
        request: StageModel.Request? = nil
    ) async -> StageModel.Outcome {
        let model = StageModel(displays: displays, mode: mode, medium: medium, request: request)
        model.onCopy = copy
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
        close()
        return outcome
    }

    func cancel() { model?.onOutcome?(.cancelled) }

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
