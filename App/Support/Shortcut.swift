import AppKit
import Carbon.HIToolbox

enum GlobalAction: String, CaseIterable, Codable {
    case captureScreen, openStage, record, measure, history

    /// What macOS also does keeps the number it has there: 3, 4 and 5. The rest sits around them.
    fileprivate var keyCode: Int {
        switch self {
        case .measure: kVK_ANSI_2
        case .captureScreen: kVK_ANSI_3
        case .openStage: kVK_ANSI_4
        case .record: kVK_ANSI_5
        case .history: kVK_ANSI_6
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .captureScreen: "Capture screen"
        case .openStage: "Capture"
        case .record: "Record"
        case .measure: "Measure"
        case .history: "History"
        }
    }
}

/// The shortcuts someone can start with. The app takes none before one of these is chosen.
enum ShortcutSet: CaseIterable {
    /// The ones of macOS, which has to let go of them.
    case macOS
    /// The same numbers with other modifiers, next to the ones of macOS.
    case separate
    case none

    var shortcuts: [GlobalAction: Shortcut] {
        let modifiers = switch self {
        case .macOS: cmdKey | shiftKey
        case .separate: controlKey | shiftKey
        case .none: 0
        }
        guard modifiers != 0 else { return [:] }
        return GlobalAction.allCases.reduce(into: [:]) {
            $0[$1] = Shortcut(keyCode: UInt32($1.keyCode), modifiers: UInt32(modifiers))
        }
    }
}

/// A key and its modifiers, in the units Carbon uses to register system-wide shortcuts.
struct Shortcut: Codable, Hashable {
    let keyCode: UInt32
    let modifiers: UInt32

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Requires ⌘, ⌃ or ⌥, because a plain letter as a global shortcut would block typing it.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers))
    }

    var symbols: String {
        let mask = Int(modifiers)
        let flags = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return flags.filter { mask & $0.0 != 0 }.map(\.1).joined() + Self.keyName(keyCode)
    }

    var eventModifiers: NSEvent.ModifierFlags {
        let mask = Int(modifiers)
        var flags: NSEvent.ModifierFlags = []
        if mask & cmdKey != 0 { flags.insert(.command) }
        if mask & shiftKey != 0 { flags.insert(.shift) }
        if mask & optionKey != 0 { flags.insert(.option) }
        if mask & controlKey != 0 { flags.insert(.control) }
        return flags
    }

    /// Whether macOS already uses this combination, in which case it never reaches the app.
    var isTakenBySystem: Bool {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr,
              let hotKeys = unmanaged?.takeRetainedValue() as? [[String: Any]] else { return false }
        return isTaken(in: hotKeys, hasTouchBar: Self.hasTouchBar)
    }

    func isTaken(in hotKeys: [[String: Any]], hasTouchBar: Bool) -> Bool {
        // The picture of the Touch Bar stays on in a Mac without one, where it does nothing and the settings hide it.
        if !hasTouchBar, Int(keyCode) == kVK_ANSI_6, Int(modifiers) & ~controlKey == cmdKey | shiftKey { return false }
        return hotKeys.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true
                && $0[kHISymbolicHotKeyCode] as? Int == Int(keyCode)
                && $0[kHISymbolicHotKeyModifiers] as? Int == Int(modifiers)
        }
    }

    /// Every model with a Touch Bar that runs macOS 26. Apple stopped making them.
    private static let hasTouchBar: Bool = {
        var model = [CChar](repeating: 0, count: 64)
        var size = model.count
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return ["MacBookPro16,1", "MacBookPro16,2", "MacBookPro16,4", "MacBookPro17,1", "Mac14,7"]
            .contains(String(decoding: model.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
    }()

    static func keyName(_ keyCode: UInt32) -> String {
        let named: [Int: String] = [
            kVK_Return: "↩", kVK_Space: String(localized: "Space"), kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        if let name = named[Int(keyCode)] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            _ = UCKeyTranslate(
                layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count, &length, &characters
            )
        }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}

/// Registers system-wide shortcuts. Carbon is still the only public API for this.
final class HotKeyCenter {
    var onAction: ((GlobalAction) -> Void)?
    /// ⌃⌘Esc, which stops recordings in macOS. It is only taken while there is one.
    var onStop: (() -> Void)? { didSet { registerStop() } }

    private var references: [EventHotKeyRef] = []
    private var stopReference: EventHotKeyRef?
    private static let stopID = UInt32(GlobalAction.allCases.count)
    private var handler: EventHandlerRef?
    private static let signature = OSType(0x5058_5348) // "PXSH"

    func register(_ shortcuts: [GlobalAction: Shortcut]) {
        installHandlerIfNeeded()
        references.forEach { UnregisterEventHotKey($0) }
        references = GlobalAction.allCases.enumerated().compactMap { index, action in
            guard let shortcut = shortcuts[action] else { return nil }
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index))
            RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &reference)
            return reference
        }
    }

    private func registerStop() {
        installHandlerIfNeeded()
        stopReference.map { _ = UnregisterEventHotKey($0) }
        stopReference = nil
        guard onStop != nil else { return }
        let id = EventHotKeyID(signature: Self.signature, id: Self.stopID)
        RegisterEventHotKey(UInt32(kVK_Escape), UInt32(cmdKey | controlKey), id, GetApplicationEventTarget(), 0, &stopReference)
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr else { return status }
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated {
                let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
                if id.id == HotKeyCenter.stopID { center.onStop?() } else { center.onAction?(GlobalAction.allCases[Int(id.id)]) }
            }
            return noErr
        }, 1, &pressed, context, &handler)
    }
}
