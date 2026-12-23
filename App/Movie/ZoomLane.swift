import PixelKit
import SwiftUI

/// The zooms of a recording, each under the moments it is for.
struct ZoomLane: View {
    let session: MovieSession
    @State private var width: CGFloat = 0
    @State private var hold: Hold?

    static let height: CGFloat = 24
    private var scale: TimelineScale { TimelineScale(width: width, inset: MovieTimeline.handle, duration: session.duration) }

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
            ForEach(session.edit.look.zooms) { zoom in
                ZoomBlock(zoom: zoom, isChosen: session.zoom?.id == zoom.id)
                    .contextMenu {
                        Button("Delete Zoom") {
                            session.select(zoom)
                            session.removeZoom()
                        }
                    }
                    .accessibilityAction { session.select(zoom) }
                    .frame(width: max(0, scale.x(zoom.end) - scale.x(zoom.start)))
                    .offset(x: scale.x(zoom.start))
            }
        }
        .frame(height: Self.height)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged(drag).onEnded { _ in
            hold = nil
            session.endDrag()
        })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func drag(_ drag: DragGesture.Value) {
        if hold == nil {
            hold = Hold(at: drag.startLocation.x, of: session.edit.look.zooms, scale: scale)
            guard let hold else { return session.tool = nil }
            session.edit.look.zooms.first { $0.id == hold.zoom }.map(session.select)
        }
        guard let hold, drag.translation.width != 0 else { return }
        let moment = hold.moment(movedBy: drag.translation.width, scale: scale)
        switch hold.part {
        case .start: session.startZoom(hold.zoom, at: moment)
        case .end: session.endZoom(hold.zoom, at: moment)
        case .whole: session.moveZoom(hold.zoom, to: moment)
        }
    }

    /// What a drag has in its hand.
    struct Hold: Equatable {
        enum Part {
            case start, end, whole
        }

        let zoom: MovieZoom.ID
        let part: Part
        /// Where that part was when it was picked up.
        private let origin: TimeInterval
        static let edge: CGFloat = 8

        init?(at x: CGFloat, of zooms: [MovieZoom], scale: TimelineScale) {
            guard let zoom = zooms.first(where: { (scale.x($0.start) ... scale.x($0.end)).contains(x) }) else { return nil }
            self.zoom = zoom.id
            part = x - scale.x(zoom.start) < Self.edge ? .start : scale.x(zoom.end) - x < Self.edge ? .end : .whole
            origin = part == .end ? zoom.end : zoom.start
        }

        /// Follows how far the pointer went, so that nothing jumps to it when it is picked up.
        func moment(movedBy distance: CGFloat, scale: TimelineScale) -> TimeInterval { scale.seconds(scale.x(origin) + distance) }
    }
}

private struct ZoomBlock: View {
    let zoom: MovieZoom
    let isChosen: Bool

    var body: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: zoom.center == nil ? "cursorarrow.motionlines" : "plus.magnifyingglass").imageScale(.small)
            Text(verbatim: Double(zoom.scale).times).monospacedDigit()
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(isChosen ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.primary))
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isChosen ? AnyShapeStyle(Color.accent) : AnyShapeStyle(.primary.opacity(0.14)), in: .rect(cornerRadius: 6))
        .overlay {
            HStack {
                edge(.leading)
                Spacer(minLength: 0)
                edge(.trailing)
            }
        }
        .clipped()
        .contentShape(.rect)
        .accessibilityElement()
        .accessibilityLabel("Zoom")
        .accessibilityValue(Text(verbatim: "\(zoom.start.tenths) – \(zoom.end.tenths)"))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }

    private func edge(_ side: HorizontalEdge) -> some View {
        Capsule()
            .fill(isChosen ? AnyShapeStyle(Color.ink.opacity(0.6)) : AnyShapeStyle(.primary.opacity(0.3)))
            .frame(width: 2, height: 10)
            .frame(width: ZoomLane.Hold.edge, height: ZoomLane.height)
            .contentShape(.rect)
            .pointerStyle(.frameResize(position: side == .leading ? .leading : .trailing))
    }
}
