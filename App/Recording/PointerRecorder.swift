import AppKit
import PixelKit

/// Notes where the pointer is while it is part of a recording, so that a zoom can follow it later. It listens to nothing and
/// changes nothing: it only looks, some thirty times a second.
final class PointerRecorder {
    private(set) var track = PointerTrack()
    private let area: () -> CGRect?
    private let location: () -> CGPoint
    private let clickCount: () -> UInt32
    private var clicksBefore: UInt32
    private var watching: Task<Void, Never>?

    /// `area` is what is being recorded, in AppKit's global coordinates, like `location`.
    init(
        over area: @escaping () -> CGRect?, location: @escaping () -> CGPoint = { NSEvent.mouseLocation },
        clickCount: @escaping () -> UInt32 = { CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown) }
    ) {
        self.area = area
        self.location = location
        self.clickCount = clickCount
        clicksBefore = clickCount()
    }

    /// Follows a window that moves. Asking where it is takes longer than asking for the pointer, so it is asked less often.
    static func area(of window: CGWindowID) -> () -> CGRect? {
        var (frame, age) = (CGRect?.none, 0)
        return {
            if age % 8 == 0 { frame = Self.frame(of: window) ?? frame }
            age += 1
            return frame
        }
    }

    private static func frame(of window: CGWindowID) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], window) as? [[CFString: Any]]
        guard let bounds = list?.first?[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
              let main = NSScreen.screens.first else { return nil }
        return CGRect(x: frame.minX, y: main.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    /// `clock` is the time in the video, or nil while it is paused.
    func start(clock: @escaping () -> TimeInterval?) {
        watching = Task { [weak self] in
            while !Task.isCancelled {
                self?.look(at: clock())
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    func stop() { watching?.cancel() }

    func look(at time: TimeInterval?) {
        let clicks = clickCount()
        defer { clicksBefore = clicks }
        guard let time, let area = area(), area.width > 0, area.height > 0 else { return }
        let point = location()
        track.note(
            CGPoint(x: (point.x - area.minX) / area.width, y: (area.maxY - point.y) / area.height), clicked: clicks != clicksBefore, at: time
        )
    }
}
