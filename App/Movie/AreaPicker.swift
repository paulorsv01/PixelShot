import PixelKit
import SwiftUI

/// A part of the recording to draw, move and resize over the whole picture.
struct AreaPicker: View {
    /// Nil until there is one.
    let area: PixelRect?
    let bounds: PixelRect
    /// How far the area can go. Nil is all of the bounds.
    var limits: PixelRect?
    /// How wide it is for its height. Nil leaves it free.
    var ratio: Double?
    /// Whether what is outside of the area steps back.
    var isDimmed = true
    /// Areas that a click takes in hand instead of this one.
    var others: [PixelRect] = []
    var pick: (Int) -> Void = { _ in }
    /// A new area begins, or the click was next to all of them.
    var begin: () -> Void = {}
    let change: (PixelRect) -> Void
    /// The drag is over.
    let commit: () -> Void

    private enum Grip {
        case new(from: PixelPoint), pick(Int), move(PixelRect), resize(PixelRect, x: HorizontalEdge?, y: VerticalEdge?)
    }

    @State private var grip: Grip?
    /// How far from an edge it still can be held.
    private static let reach: CGFloat = 10

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / CGFloat(bounds.width)
            let frame = area.map { $0.cgRect.applying(CGAffineTransform(scaleX: scale, y: scale)) }
            ZStack(alignment: .topLeading) {
                Color.clear
                if let frame {
                    if isDimmed {
                        Path { path in
                            path.addRect(CGRect(origin: .zero, size: geometry.size))
                            path.addRect(frame)
                        }
                        .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                    }
                    Rectangle().strokeBorder(Color.accent, lineWidth: 1).frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                    ForEach(Array(corners(of: frame).enumerated()), id: \.offset) { _, corner in
                        Circle().fill(.white).strokeBorder(.black.opacity(0.3), lineWidth: 0.5).frame(width: 9, height: 9)
                            .position(corner)
                    }
                }
            }
            .contentShape(.rect)
            .onContinuousHover { hover in
                guard grip == nil, case let .active(point) = hover else { return }
                cursor(of: self.grip(at: point, scale: scale)).set()
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let grip = self.grip ?? takeHold(at: drag.startLocation, scale: scale)
                self.grip = grip
                pull(grip, drag, scale: scale)
            }.onEnded { _ in
                grip = nil
                commit()
            })
        }
        .accessibilityHidden(true)
    }

    private func corners(of frame: CGRect) -> [CGPoint] {
        [frame.minX, frame.maxX].flatMap { x in [frame.minY, frame.maxY].map { CGPoint(x: x, y: $0) } }
    }

    private var room: PixelRect { limits ?? bounds }

    private func pixel(_ point: CGPoint, scale: CGFloat) -> PixelPoint {
        PixelPoint(
            x: min(max(Int((point.x / scale).rounded()), room.x), room.maxX), y: min(max(Int((point.y / scale).rounded()), room.y), room.maxY)
        )
    }

    private func takeHold(at point: CGPoint, scale: CGFloat) -> Grip {
        let grip = grip(at: point, scale: scale)
        switch grip {
        case .new: begin()
        case let .pick(index):
            pick(index)
            return .move(others[index])
        default: break
        }
        return grip
    }

    private func grip(at point: CGPoint, scale: CGFloat) -> Grip {
        areaGrip(at: point, scale: scale) ?? others.lastIndex { $0.contains(pixel(point, scale: scale)) }.map(Grip.pick)
            ?? .new(from: pixel(point, scale: scale))
    }

    private func areaGrip(at point: CGPoint, scale: CGFloat) -> Grip? {
        guard let area else { return nil }
        let frame = area.cgRect.applying(CGAffineTransform(scaleX: scale, y: scale))
        guard frame.insetBy(dx: -Self.reach, dy: -Self.reach).contains(point) else { return nil }
        let x: HorizontalEdge? = abs(point.x - frame.minX) < Self.reach ? .leading : abs(point.x - frame.maxX) < Self.reach ? .trailing : nil
        let y: VerticalEdge? = abs(point.y - frame.minY) < Self.reach ? .top : abs(point.y - frame.maxY) < Self.reach ? .bottom : nil
        // One side alone can't change without the other when the ratio is fixed.
        if (x != nil && y != nil) || (ratio == nil && (x != nil || y != nil)) { return .resize(area, x: x, y: y) }
        return .move(area)
    }

    private func pull(_ grip: Grip, _ drag: DragGesture.Value, scale: CGFloat) {
        let point = pixel(drag.location, scale: scale)
        switch grip {
        case .pick: break
        case let .new(start): report(rect(from: start, to: point))
        case let .move(area):
            report(area.moved(
                x: Int((drag.translation.width / scale).rounded()), y: Int((drag.translation.height / scale).rounded()), within: room
            ))
        case let .resize(area, x, y):
            // The corner across from the one that is held stays where it is.
            let fixed = PixelPoint(x: x == .leading ? area.maxX : area.x, y: y == .top ? area.maxY : area.y)
            let moving = PixelPoint(
                x: x == nil ? area.maxX : point.x, y: y == nil ? area.maxY : point.y
            )
            report(rect(from: fixed, to: moving))
        }
    }

    private func rect(from start: PixelPoint, to end: PixelPoint) -> PixelRect {
        ratio.map { PixelRect(from: start, to: end, ratio: $0, within: room) } ?? PixelRect(from: start, to: end)
    }

    /// A click without a drag is no area.
    private func report(_ area: PixelRect) {
        if area.width >= 16, area.height >= 16 { change(area) }
    }

    private func cursor(of grip: Grip) -> NSCursor {
        switch grip {
        case .new: .crosshair
        case .pick: .pointingHand
        case .move: .openHand
        case let .resize(_, x, y):
            switch (x, y) {
            case (.leading?, .top?): .frameResize(position: .topLeft, directions: .all)
            case (.trailing?, .top?): .frameResize(position: .topRight, directions: .all)
            case (.leading?, .bottom?): .frameResize(position: .bottomLeft, directions: .all)
            case (.trailing?, .bottom?): .frameResize(position: .bottomRight, directions: .all)
            case (.leading?, nil): .frameResize(position: .left, directions: .all)
            case (.trailing?, nil): .frameResize(position: .right, directions: .all)
            case (nil, .top?): .frameResize(position: .top, directions: .all)
            default: .frameResize(position: .bottom, directions: .all)
            }
        }
    }
}
