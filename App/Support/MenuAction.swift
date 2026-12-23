import AppKit

/// Runs a closure from an item of a menu.
final class MenuAction: NSObject {
    private let perform: () -> Void

    private init(_ perform: @escaping () -> Void) { self.perform = perform }

    static func item(_ title: String, isOn: Bool = false, key: String = "", modifiers: NSEvent.ModifierFlags = [], perform: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(perform)
        let item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = action
        // The item doesn't hold its target.
        item.representedObject = action
        item.state = isOn ? .on : .off
        return item
    }

    @objc private func run() { perform() }
}
