import PixelKit
import SwiftUI

/// What only happens in a part of the recording, each thing under the moments it is for.
struct TimeLane: View {
    struct Span: Identifiable {
        let id: UUID
        let start: TimeInterval
        let end: TimeInterval
        let title: LocalizedStringKey
        let symbol: String
        /// Says the most important thing about it.
        var detail = ""
        let delete: LocalizedStringKey
    }

    let session: MovieSession
    let spans: [Span]
    let chosen: UUID?
    let select: (UUID) -> Void
    let change: (UUID, Hold.Part, TimeInterval) -> Void
    let delete: () -> Void
    @State private var width: CGFloat = 0
    @State private var hold: Hold?

    static let height: CGFloat = 24
    private var scale: TimelineScale { TimelineScale(width: width, inset: MovieTimeline.handle, duration: session.duration) }

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
            ForEach(spans) { span in
                Block(span: span, isChosen: chosen == span.id)
                    .contextMenu {
                        Button(span.delete) {
                            select(span.id)
                            delete()
                        }
                    }
                    .accessibilityAction { select(span.id) }
                    .frame(width: max(0, scale.x(span.end) - scale.x(span.start)))
                    .offset(x: scale.x(span.start))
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
            hold = Hold(at: drag.startLocation.x, of: spans, scale: scale)
            guard let hold else { return session.tool = nil }
            select(hold.span)
        }
        guard let hold, drag.translation.width != 0 else { return }
        change(hold.span, hold.part, hold.moment(movedBy: drag.translation.width, scale: scale))
    }

    /// What a drag has in its hand.
    struct Hold: Equatable {
        enum Part {
            case start, end, whole
        }

        let span: UUID
        let part: Part
        /// Where that part was when it was picked up.
        private let origin: TimeInterval
        static let edge: CGFloat = 8

        init?(at x: CGFloat, of spans: [Span], scale: TimelineScale) {
            guard let span = spans.first(where: { (scale.x($0.start) ... scale.x($0.end)).contains(x) }) else { return nil }
            self.span = span.id
            part = x - scale.x(span.start) < Self.edge ? .start : scale.x(span.end) - x < Self.edge ? .end : .whole
            origin = part == .end ? span.end : span.start
        }

        /// Follows how far the pointer went, so that nothing jumps to it when it is picked up.
        func moment(movedBy distance: CGFloat, scale: TimelineScale) -> TimeInterval { scale.seconds(scale.x(origin) + distance) }
    }
}

private struct Block: View {
    let span: TimeLane.Span
    let isChosen: Bool

    var body: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: span.symbol).imageScale(.small)
            Text(verbatim: span.detail).monospacedDigit()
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
        .accessibilityLabel(span.title)
        .accessibilityValue(Text(verbatim: "\(span.start.tenths) – \(span.end.tenths)"))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }

    private func edge(_ side: HorizontalEdge) -> some View {
        Capsule()
            .fill(isChosen ? AnyShapeStyle(Color.ink.opacity(0.6)) : AnyShapeStyle(.primary.opacity(0.3)))
            .frame(width: 2, height: 10)
            .frame(width: TimeLane.Hold.edge, height: TimeLane.height)
            .contentShape(.rect)
            .pointerStyle(.frameResize(position: side == .leading ? .leading : .trailing))
    }
}

extension TimeLane {
    static func zooms(of session: MovieSession) -> TimeLane {
        TimeLane(
            session: session, spans: session.edit.look.zooms.map(Span.init), chosen: session.zoom?.id,
            select: { id in session.edit.look.zooms.first { $0.id == id }.map(session.select) },
            change: { id, part, moment in
                switch part {
                case .start: session.startZoom(id, at: moment)
                case .end: session.endZoom(id, at: moment)
                case .whole: session.moveZoom(id, to: moment)
                }
            },
            delete: session.removeZoom
        )
    }

    static func captions(of session: MovieSession) -> TimeLane {
        TimeLane(
            session: session, spans: session.edit.look.captions.map(Span.init), chosen: session.caption?.id,
            select: { id in session.edit.look.captions.first { $0.id == id }.map(session.select) },
            change: { id, part, moment in
                switch part {
                case .start: session.startCaption(id, at: moment)
                case .end: session.endCaption(id, at: moment)
                case .whole: session.moveCaption(id, to: moment)
                }
            },
            delete: session.removeCaption
        )
    }

    /// Only the chosen one, because they can be there at the same time.
    static func cover(_ cover: MovieCover, of session: MovieSession) -> TimeLane {
        TimeLane(
            session: session, spans: [Span(cover, duration: session.duration)], chosen: cover.id, select: { _ in },
            change: { id, part, moment in
                switch part {
                case .start: session.startCover(id, at: moment)
                case .end: session.endCover(id, at: moment)
                case .whole: session.moveCover(id, to: moment)
                }
            },
            delete: session.removeCover
        )
    }
}

extension TimeLane.Span {
    init(_ zoom: MovieZoom) {
        self.init(
            id: zoom.id, start: zoom.start, end: zoom.end, title: "Zoom",
            symbol: zoom.center == nil ? "cursorarrow.motionlines" : "plus.magnifyingglass", detail: Double(zoom.scale).times, delete: "Delete Zoom"
        )
    }

    init(_ caption: MovieCaption) {
        self.init(
            id: caption.id, start: caption.start, end: caption.end, title: "Caption", symbol: "text.bubble", detail: caption.text, delete: "Delete Caption"
        )
    }

    init(_ cover: MovieCover, duration: TimeInterval) {
        let end = cover.end ?? duration
        self.init(
            id: cover.id, start: cover.start, end: end, title: "Redaction", symbol: "rectangle.fill",
            detail: (end - cover.start).tenths, delete: "Delete Redaction"
        )
    }
}
