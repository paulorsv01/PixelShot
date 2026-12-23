import AppKit
import Testing
@testable import PixelShot

/// Movements over the captures waiting in the corner, as the events that a mouse and a trackpad send.
@MainActor @Suite(.serialized)
struct ThumbnailTests {
    private let stack = ThumbnailStack()
    private let panel: ThumbnailPanel
    /// Inside the lowest card, and far enough from the edge of the window to move both ways.
    private let start = CGPoint(x: 120, y: 60)

    init() {
        let nothing: (UUID) -> Void = { _ in }
        panel = ThumbnailPanel(stack: stack, actions: ThumbnailActions(
            copy: nothing, save: nothing, edit: nothing, pin: nothing, copyText: nothing, handOff: nothing, compare: nothing,
            dragFile: { _ in nil }
        ))
        panel.setFrame(CGRect(x: 0, y: 0, width: ThumbnailStackView.width, height: 720), display: false)
        for _ in 0 ..< 2 { stack.add(UUID(), image: Screens.image(width: 40, height: 30, boxes: []), lifetime: 5) }
    }

    private var lowest: UUID { stack.items[stack.items.count - 1].id }

    /// Presses, moves in steps and stops before letting go. Leaves the time of the last event.
    @discardableResult
    private func press(_ path: [CGVector], over duration: TimeInterval) throws -> TimeInterval {
        try send(.leftMouseDown, .zero, at: 0)
        for (index, step) in path.enumerated() {
            try send(.leftMouseDragged, step, at: duration * Double(index + 1) / Double(path.count))
        }
        return duration
    }

    private func send(_ type: NSEvent.EventType, _ travel: CGVector, at time: TimeInterval) throws {
        panel.sendEvent(try #require(NSEvent.mouseEvent(
            with: type, location: CGPoint(x: start.x + travel.dx, y: start.y + travel.dy), modifierFlags: [], timestamp: time,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )))
    }

    private func line(_ x: CGFloat, _ y: CGFloat = 0) -> [CGVector] {
        (1 ... 10).map { CGVector(dx: x * CGFloat($0) / 10, dy: y * CGFloat($0) / 10) }
    }

    /// Two fingers on a trackpad, in the direction that they go.
    private func swipe(_ x: Int32, _ y: Int32 = 0, times: Int, every interval: TimeInterval, end: NSEvent.Phase = .ended) throws {
        for index in 0 ... times {
            // The numbers of the event are not the ones of NSEvent: 1 begins, 2 changes, 4 ends, 8 cancels.
            let phase: Int64 = index == 0 ? 1 : index < times ? 2 : end == .ended ? 4 : 8
            let event = try #require(CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: index < times ? y : 0,
                wheel2: index < times ? x : 0, wheel3: 0
            ))
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            let point = panel.convertPoint(toScreen: start)
            event.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
            event.timestamp = CGEventTimestamp(Double(index) * interval * 1_000_000_000)
            panel.sendEvent(try #require(NSEvent(cgEvent: event)))
        }
    }

    @Test(arguments: [-1, 1] as [CGFloat])
    func `A card pulled to its edge follows the pointer and leaves when released`(edge: CGFloat) throws {
        panel.edge = edge
        let (thrown, other) = (lowest, stack.items[0].id)
        let end = try press(line(edge * 110, 8), over: 1)
        #expect(stack.items.last?.offset == edge * 110)
        try send(.leftMouseUp, CGVector(dx: edge * 110, dy: 8), at: end + 1)
        #expect(stack.items.map(\.id) == [other])
        #expect(thrown != other)
    }

    @Test func `A short pull goes back to its place, and a short flick doesn't`() throws {
        try press(line(-45), over: 1)
        try send(.leftMouseUp, CGVector(dx: -45, dy: 0), at: 2)
        #expect(stack.items.map(\.offset) == [0, 0])

        try press(line(-45), over: 0.06)
        try send(.leftMouseUp, CGVector(dx: -45, dy: 0), at: 0.065)
        #expect(stack.items.count == 1)
    }

    /// Those are for taking the file to another app.
    @Test(arguments: [CGVector(dx: 100, dy: 0), CGVector(dx: 0, dy: 100), CGVector(dx: -60, dy: 100)])
    func `Any other way leaves the card where it is`(travel: CGVector) {
        var movement = ThumbnailThrow(UUID(), from: start, edge: -1, at: 0)
        movement.move(to: CGPoint(x: start.x + travel.dx, y: start.y + travel.dy), at: 0.05)
        #expect(movement.aim == .elsewhere)
        #expect(movement.offset == 0)
        #expect(!movement.isThrown(at: 0.05))
    }

    @Test func `Turning away from the edge takes the file instead`() {
        var movement = ThumbnailThrow(UUID(), from: start, edge: -1, at: 0)
        movement.move(to: CGPoint(x: start.x - 30, y: start.y), at: 0.1)
        #expect(movement.aim == .edge)
        movement.move(to: CGPoint(x: start.x + 60, y: start.y + 10), at: 0.2)
        #expect(movement.aim == .elsewhere)
    }

    /// The pointer can't go further than the screen, so half a card is out of reach from there.
    @Test func `A card taken close to the edge of the screen can still be thrown`() {
        var movement = ThumbnailThrow(UUID(), from: CGPoint(x: 30, y: 60), edge: -1, room: 28, at: 0)
        movement.move(to: CGPoint(x: 0, y: 60), at: 0.5)
        #expect(movement.isThrown(at: 2))
    }

    @Test func `Two fingers throw one card after the other`() throws {
        let direction: Int32 = try fingersToTheLeft()
        try swipe(direction * 15, 1, times: 10, every: 0.016)
        #expect(stack.items.count == 1)
        try swipe(direction * 15, 1, times: 10, every: 0.016)
        #expect(stack.items.isEmpty)
    }

    @Test func `Fingers that go up, the other way or give up throw nothing`() throws {
        let direction: Int32 = try fingersToTheLeft()
        try swipe(0, 15, times: 10, every: 0.016)
        try swipe(-direction * 15, times: 10, every: 0.016)
        try swipe(direction * 15, times: 10, every: 0.016, end: .cancelled)
        #expect(stack.items.map(\.offset) == [0, 0])
    }

    /// Which sign it is depends on the direction of scrolling chosen on this Mac.
    private func fingersToTheLeft() throws -> Int32 {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 1, wheel3: 0))
        return try #require(NSEvent(cgEvent: event)).isDirectionInvertedFromDevice ? -1 : 1
    }

    @Test func `A card in the hand doesn't run out of time`() throws {
        try press(line(-45), over: 1)
        let held = lowest
        stack.advance(by: 10)
        #expect(stack.items.map(\.id) == [held])
    }
}
