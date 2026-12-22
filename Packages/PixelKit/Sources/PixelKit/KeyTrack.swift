import Foundation

/// The keys pressed during a recording, as somebody who watches it sees them.
public struct KeyTrack: Hashable, Sendable {
    public enum Press: Hashable, Sendable {
        /// Keys that are held together, such as ⌘ ⇧ 4, or one that does something by itself, such as ↩.
        case keys([String])
        case text(String)
        /// Takes back the last letter.
        case erase
    }

    public struct Label: Hashable, Sendable {
        public fileprivate(set) var caps: [String]
        /// How many times in a row the same keys were pressed.
        public fileprivate(set) var count = 1
        public fileprivate(set) var isText = false
        public fileprivate(set) var start: TimeInterval
        public fileprivate(set) var end: TimeInterval
    }

    public private(set) var labels: [Label] = []
    /// Long enough to read, and to see that a second press belongs to the first.
    static let hold: TimeInterval = 1.6
    public static let fade: TimeInterval = 0.2
    /// Only the end of what is typed fits on the screen.
    private static let longestText = 28

    public init() {}

    public var isEmpty: Bool { labels.isEmpty }

    public mutating func press(_ press: Press, at time: TimeInterval) {
        let current = labels.last.flatMap { $0.end > time ? $0 : nil }
        switch press {
        case let .keys(keys):
            if var current, !current.isText, current.caps == keys {
                current.count += 1
                return replaceLast(with: current, at: time)
            }
            add(Label(caps: keys, start: time, end: time), at: time)
        case let .text(text):
            if var current, current.isText {
                current.caps = [String((current.caps[0] + text).suffix(Self.longestText))]
                return replaceLast(with: current, at: time)
            }
            // A label for a space alone would be an empty box.
            guard text.contains(where: { !$0.isWhitespace }) else { return }
            add(Label(caps: [text], isText: true, start: time, end: time), at: time)
        case .erase:
            guard var current, current.isText else { return add(Label(caps: ["⌫"], start: time, end: time), at: time) }
            current.caps = [String(current.caps[0].dropLast())]
            if current.caps[0].allSatisfy(\.isWhitespace) { return labels[labels.count - 1].end = time }
            replaceLast(with: current, at: time)
        }
    }

    /// What to show at a moment and how much of it, from 0 to 1.
    public func label(at time: TimeInterval) -> (label: Label, opacity: Double)? {
        guard let label = labels.last(where: { $0.start <= time }), label.end > time else { return nil }
        return (label, min(1, (label.end - time) / Self.fade))
    }

    /// Every change is a label of its own, because the video has to show each letter when it was typed.
    private mutating func replaceLast(with label: Label, at time: TimeInterval) {
        var label = label
        label.start = time
        add(label, at: time)
    }

    private mutating func add(_ label: Label, at time: TimeInterval) {
        if let last = labels.last, last.end > time { labels[labels.count - 1].end = time }
        var label = label
        label.end = time + Self.hold
        labels.append(label)
    }
}
