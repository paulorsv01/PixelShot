import AppKit
import Carbon.HIToolbox
import PixelKit

/// Listens to the keyboard while a recording shows its keys, and at no other time. It can't change what is typed.
final class KeyMonitor {
    /// macOS calls this Input Monitoring.
    static var isAllowed: Bool { CGPreflightListenEventAccess() }

    private let onPress: (KeyTrack.Press) -> Void
    private let shown: ShownKeys
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    init(_ shown: ShownKeys, onPress: @escaping (KeyTrack.Press) -> Void) {
        self.shown = shown
        self.onPress = onPress
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            // The tap runs on the main run loop.
            MainActor.assumeIsolated {
                Unmanaged<KeyMonitor>.fromOpaque(context).takeUnretainedValue().receive(type, event)
            }
            return Unmanaged.passUnretained(event)
        }
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue), callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let tap else { return }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(tap)
        self.tap = nil
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        // macOS turns off a tap that took too long once.
        if type == .tapDisabledByTimeout, let tap { return CGEvent.tapEnable(tap: tap, enable: true) }
        // macOS keeps password fields to itself. Asking again costs nothing and is what people count on.
        guard type == .keyDown, !IsSecureEventInputEnabled(), let event = NSEvent(cgEvent: event) else { return }
        if let press = Self.press(
            keyCode: event.keyCode, flags: event.modifierFlags, characters: event.characters ?? "", isRepeat: event.isARepeat, shown: shown
        ) { onPress(press) }
    }

    /// What a key means for somebody who watches. Nil when it isn't shown.
    static func press(
        keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String, isRepeat: Bool, shown: ShownKeys
    ) -> KeyTrack.Press? {
        let code = Int(keyCode)
        // Stops the recording, which is about to end without this on it.
        if code == kVK_Escape, flags.contains([.control, .command]) { return nil }
        let isTyping = characters.contains { !$0.isWhitespace && !$0.isControl } && !Self.named.contains(code)
        // With Option alone, many keyboards type accents and symbols.
        let isShortcut = !flags.isDisjoint(with: [.command, .control]) || (flags.contains(.option) && !isTyping)
        // A key held down would count up to a number that means nothing.
        if isShortcut { return isRepeat ? nil : .keys(symbols(flags) + [Shortcut.keyName(UInt32(keyCode))]) }
        if Self.functions.contains(code) { return isRepeat ? nil : .keys([Shortcut.keyName(UInt32(keyCode))]) }
        guard shown == .all else { return nil }
        switch code {
        case kVK_Delete: return .erase
        case kVK_Space: return .text(" ")
        case _ where Self.named.contains(code):
            return isRepeat ? nil : .keys(symbols(flags) + [Shortcut.keyName(UInt32(keyCode))])
        default: return isTyping ? .text(characters) : nil
        }
    }

    private static func symbols(_ flags: NSEvent.ModifierFlags) -> [String] {
        [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].filter { flags.contains($0.0) }.map(\.1)
    }

    /// Keys that do something in every app and type nothing.
    private static let functions: Set<Int> = [
        kVK_Escape, kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
    ]
    private static let named: Set<Int> = functions.union([
        kVK_Return, kVK_Tab, kVK_Delete, kVK_Space, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
    ])
}

private extension Character {
    /// The arrows and the function keys arrive as private characters.
    var isControl: Bool { unicodeScalars.allSatisfy { $0.properties.generalCategory == .control || (0xF700 ... 0xF8FF).contains($0.value) } }
}
