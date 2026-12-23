import AppKit
import SwiftUI

/// A movement that starts on a thumbnail. Towards the edge of the screen it throws the capture away, and any other way
/// takes the file to another app. The first points decide, and turning clearly decides again.
struct ThumbnailThrow {
    enum Aim { case undecided, edge, elsewhere }

    let id: UUID
    /// Where the edge is: -1 to the left, 1 to the right.
    let edge: CGFloat
    /// How far the card has to go. The pointer stops at the edge of the screen, so starting close to it asks for less.
    let reach: CGFloat
    private(set) var aim = Aim.undecided
    private(set) var point: CGPoint
    private let start: CGPoint
    private var path: [(time: TimeInterval, distance: CGFloat)]

    init(_ id: UUID, from start: CGPoint, edge: CGFloat, room: CGFloat = .infinity, at time: TimeInterval) {
        self.id = id
        self.edge = edge
        self.start = start
        reach = min(ThumbnailStackView.card.width / 2, max(1, room))
        point = start
        path = [(time, 0)]
    }

    /// How far the card is from its place. It never leaves it the other way.
    var offset: CGFloat { aim == .edge ? edge * max(0, distance) : 0 }

    private var distance: CGFloat { (point.x - start.x) * edge }

    mutating func move(to point: CGPoint, at time: TimeInterval) {
        self.point = point
        path.removeAll { time - $0.time > 0.1 }
        path.append((time, distance))
        let drift = abs(point.y - start.y), length = hypot(distance, drift)
        switch aim {
        case .undecided where length >= 4: aim = distance > drift ? .edge : .elsewhere
        case .edge where length > 40 && distance < reach && distance <= drift: aim = .elsewhere
        default: break
        }
    }

    /// Whether letting go now throws the card: it went far enough, or is fast enough to get there.
    func isThrown(at time: TimeInterval) -> Bool {
        guard aim == .edge, distance > 0 else { return false }
        let recent = path.first { time - $0.time <= 0.1 }
        let speed = recent.map { (distance - $0.distance) / max(0.01, time - $0.time) } ?? 0
        return distance + speed * 0.15 >= reach
    }
}

/// The window of the corner. It sees each movement before the cards do, because the buttons cover most of a card and
/// would keep the ones that start on them.
final class ThumbnailPanel: NSPanel {
    var edge: CGFloat = -1
    private let stack: ThumbnailStack
    private var movement: ThumbnailThrow?

    init(stack: ThumbnailStack, actions: ThumbnailActions) {
        self.stack = stack
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: ThumbnailStackView(stack: stack, actions: actions))
    }

    override func sendEvent(_ event: NSEvent) {
        let isTaken = switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: takesDrag(event)
        case .scrollWheel: takesSwipe(event)
        default: false
        }
        if !isTaken { super.sendEvent(event) }
    }

    private func takesDrag(_ event: NSEvent) -> Bool {
        let point = event.locationInWindow
        switch event.type {
        case .leftMouseDown:
            let x = convertPoint(toScreen: point).x
            // The pointer stops a point before the end of the screen.
            begin(at: point, room: screen.map { (edge < 0 ? x - $0.frame.minX : $0.frame.maxX - x) - 2 } ?? .infinity, event)
            return false
        case .leftMouseDragged:
            guard movement != nil else { return false }
            follow(to: point, event)
            return movement?.aim != .elsewhere
        default:
            guard movement?.aim == .edge else { movement = nil; return false }
            finish(event)
            // The card saw the press and still waits for the release. Far away, it doesn't count as a click.
            if let release = NSEvent.mouseEvent(
                with: .leftMouseUp, location: CGPoint(x: -10_000, y: -10_000), modifierFlags: [], timestamp: event.timestamp,
                windowNumber: windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: 0, pressure: 0
            ) { super.sendEvent(release) }
            return true
        }
    }

    /// Two fingers on a trackpad, or one on a Magic Mouse. A wheel has no phases and does nothing.
    private func takesSwipe(_ event: NSEvent) -> Bool {
        if event.phase == .began { begin(at: event.window == nil ? convertPoint(fromScreen: event.locationInWindow) : event.locationInWindow, event) }
        guard let movement, !event.phase.isEmpty else { return false }
        // The card goes with the fingers, whichever way the pages scroll.
        let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        follow(to: CGPoint(
            x: movement.point.x + event.scrollingDeltaX * direction, y: movement.point.y + event.scrollingDeltaY * direction
        ), event)
        if event.phase == .ended { finish(event) } else if event.phase == .cancelled { putBack() }
        return true
    }

    private func begin(at point: CGPoint, room: CGFloat = .infinity, _ event: NSEvent) {
        putBack()
        movement = ThumbnailStackView.position(at: point, of: stack.items.count).map {
            ThumbnailThrow(stack.items[$0].id, from: point, edge: edge, room: room, at: event.timestamp)
        }
    }

    private func follow(to point: CGPoint, _ event: NSEvent) {
        movement?.move(to: point, at: event.timestamp)
        guard let movement else { return }
        if movement.aim == .elsewhere { returnCard(movement.id) } else { stack.slide(movement.id, to: movement.offset) }
    }

    private func finish(_ event: NSEvent) {
        if let movement, movement.isThrown(at: event.timestamp) {
            stack.remove(movement.id)
            self.movement = nil
        } else {
            putBack()
        }
    }

    private func putBack() {
        if let movement { returnCard(movement.id) }
        movement = nil
    }

    private func returnCard(_ id: UUID) {
        withAnimation(.snappy(duration: 0.3, extraBounce: 0.1)) { stack.slide(id, to: 0) }
    }
}
