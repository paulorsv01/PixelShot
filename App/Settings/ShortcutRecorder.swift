import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Click it and press the new shortcut. Delete removes it and Esc keeps the current one.
struct ShortcutRecorder: NSViewRepresentable {
    let shortcut: Shortcut?
    let onRecording: (Bool) -> Void
    let onChange: (Shortcut?) -> Void

    func makeNSView(context _: Context) -> RecorderButton { RecorderButton() }

    func updateNSView(_ button: RecorderButton, context _: Context) {
        button.shortcut = shortcut
        button.onRecording = onRecording
        button.onChange = onChange
    }
}

final class RecorderButton: NSButton {
    var shortcut: Shortcut? { didSet { updateTitle() } }
    var onRecording: ((Bool) -> Void)?
    var onChange: ((Shortcut?) -> Void)?

    private var isRecording = false {
        didSet {
            guard isRecording != oldValue else { return }
            updateTitle()
            onRecording?(isRecording)
        }
    }

    init() {
        super.init(frame: .zero)
        bezelStyle = .push
        target = self
        action = #selector(startRecording)
        updateTitle()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var acceptsFirstResponder: Bool { true }

    @objc private func startRecording() {
        window?.makeFirstResponder(self)
        isRecording = true
    }

    override func resignFirstResponder() -> Bool {
        isRecording = false
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        isRecording ? record(event) : super.keyDown(with: event)
    }

    private func record(_ event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Escape: break
        case kVK_Delete where event.modifierFlags.isDisjoint(with: [.command, .control, .option]): onChange?(nil)
        default:
            guard let shortcut = Shortcut(event) else { return NSSound.beep() }
            onChange?(shortcut)
        }
        // The new value has to be stored before the shortcuts are registered again.
        isRecording = false
    }

    private func updateTitle() {
        title = isRecording ? String(localized: "Press a shortcut") : shortcut?.symbols ?? String(localized: "None")
    }
}
