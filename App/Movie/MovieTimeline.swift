import PixelKit
import SwiftUI

/// The whole recording, with what stays between handles and what was cut in the dark.
struct MovieTimeline: View {
    let session: MovieSession

    private enum Grip: Equatable {
        case start(Int), end(Int), playhead
    }

    /// A handle to pull an end of what stays. It stands outside of it, over what was cut.
    private struct Handle: Identifiable {
        let grip: Grip
        let side: HorizontalEdge
        let moment: TimeInterval
        let frame: ClosedRange<CGFloat>
        var id: String { "\(grip)" }
        var middle: CGFloat { (frame.lowerBound + frame.upperBound) / 2 }
        var width: CGFloat { frame.upperBound - frame.lowerBound }
    }

    @State private var grip: Grip?
    @State private var width: CGFloat = 0

    private static let height: CGFloat = 48
    private static let handle: CGFloat = 14
    private var scale: TimelineScale { TimelineScale(width: width, inset: Self.handle, duration: session.duration) }
    private var clips: [MovieEdit.Clip] { session.edit.clips }

    var body: some View {
        ZStack(alignment: .leading) {
            filmstrip
            shade(from: Self.handle, to: scale.x(session.edit.start))
            ForEach(session.edit.gaps, id: \.self) { shade(from: scale.x($0.lowerBound), to: scale.x($0.upperBound)) }
            shade(from: scale.x(session.edit.end), to: width - Self.handle)
            ForEach(Array(clips.enumerated()), id: \.offset) { index, clip in
                ClipMark(
                    speed: clip.speed, isCurrent: clips.count > 1 && index == session.currentClip,
                    isSplit: index > 0 && clips[index - 1].end == clip.start
                )
                .frame(width: max(0, scale.x(clip.end) - scale.x(clip.start)), height: Self.height)
                .offset(x: scale.x(clip.start))
            }
            Playhead(session: session, scale: scale)
            ForEach(runs, id: \.lowerBound) { outline($0) }
            ForEach(handles) { view(of: $0) }
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged(drag).onEnded { _ in
            grip = nil
            session.endDrag()
        })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: Int(width / 100)) {
            guard width > 0 else { return }
            let aspect = CGFloat(session.record.pixelWidth) / CGFloat(session.record.pixelHeight)
            // Very narrow recordings would ask for hundreds of pictures.
            await session.loadFilmstrip(count: min(40, max(4, Int((width / (Self.height * aspect)).rounded(.up)))), height: Int(Self.height) * 2)
        }
    }

    private var filmstrip: some View {
        HStack(spacing: 0) {
            ForEach(Array(session.filmstrip.enumerated()), id: \.offset) { _, image in
                Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFill() }.clipped()
            }
        }
        .frame(height: Self.height)
        .background(.quaternary)
        .clipShape(.rect(cornerRadius: Space.xs))
        .padding(.horizontal, Self.handle)
        .accessibilityHidden(true)
    }

    private func shade(from: CGFloat, to: CGFloat) -> some View {
        Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, to - from)).offset(x: from).allowsHitTesting(false)
    }

    // MARK: - Handles

    /// Neutral until something is changed, so that the accent means there is an edit.
    private var tint: AnyShapeStyle { session.isWhole ? AnyShapeStyle(.gray) : AnyShapeStyle(Color.accent) }

    /// Clips that touch are held together by one pair of handles.
    private var runs: [ClosedRange<Int>] {
        clips.indices.reduce(into: []) { runs, index in
            if let last = runs.last, clips[index - 1].end == clips[index].start {
                runs[runs.count - 1] = last.lowerBound ... index
            } else {
                runs.append(index ... index)
            }
        }
    }

    private var handles: [Handle] {
        runs.flatMap { run in
            let (first, last) = (clips[run.lowerBound], clips[run.upperBound])
            let (start, end) = (scale.x(first.start), scale.x(last.end))
            // Two of them share what was cut when there is no room for both.
            let before = run.lowerBound > 0 ? (start - scale.x(clips[run.lowerBound - 1].end)) / 2 : Self.handle
            let after = run.upperBound < clips.count - 1 ? (scale.x(clips[run.upperBound + 1].start) - end) / 2 : Self.handle
            return [
                Handle(
                    grip: .start(run.lowerBound), side: .leading, moment: first.start, frame: start - min(Self.handle, before) ... start
                ),
                Handle(grip: .end(run.upperBound), side: .trailing, moment: last.end, frame: end ... end + min(Self.handle, after)),
            ]
        }
    }

    private func outline(_ run: ClosedRange<Int>) -> some View {
        let ends = handles.filter { $0.grip == .start(run.lowerBound) || $0.grip == .end(run.upperBound) }
        let (left, right) = (ends[0].frame.lowerBound, ends[1].frame.upperBound)
        return RoundedRectangle(cornerRadius: Space.s)
            .strokeBorder(tint, lineWidth: 2)
            .frame(width: max(0, right - left))
            .offset(x: left)
            .allowsHitTesting(false)
    }

    private func view(of handle: Handle) -> some View {
        UnevenRoundedRectangle(cornerRadii: handle.side == .leading
            ? .init(topLeading: Space.s, bottomLeading: Space.s) : .init(bottomTrailing: Space.s, topTrailing: Space.s))
            .fill(tint)
            .overlay {
                Capsule().fill(session.isWhole ? AnyShapeStyle(.white) : AnyShapeStyle(Color.ink)).frame(width: min(2, handle.width / 3), height: 16)
            }
            .frame(width: handle.width)
            .offset(x: handle.frame.lowerBound)
            .pointerStyle(.frameResize(position: handle.side == .leading ? .leading : .trailing))
            .accessibilityElement()
            .accessibilityLabel(handle.side == .leading ? "Start" : "End")
            .accessibilityValue(Text(verbatim: handle.moment.tenths))
            .accessibilityAdjustableAction {
                pull(handle.grip, to: handle.moment + ($0 == .increment ? 0.1 : -0.1))
                session.endDrag()
            }
    }

    private func pull(_ grip: Grip, to moment: TimeInterval) {
        switch grip {
        case let .start(clip): session.moveStart(of: clip, to: moment)
        case let .end(clip): session.moveEnd(of: clip, to: moment)
        case .playhead: session.scrub(to: moment)
        }
    }

    private func drag(_ drag: DragGesture.Value) {
        let grip = grip ?? grip(at: drag.startLocation.x)
        self.grip = grip
        // Handles are held by their middle, which sits outside the moment they mark.
        let reach: CGFloat = switch grip {
        case .start: Self.handle / 2
        case .end: -Self.handle / 2
        case .playhead: 0
        }
        pull(grip, to: scale.seconds(drag.location.x + reach))
    }

    /// A little more than the handle itself, since missing it would move the playhead instead.
    private func grip(at x: CGFloat) -> Grip {
        let near = handles.filter { ($0.frame.lowerBound - Self.handle / 2 ... $0.frame.upperBound + 2).contains(x) || $0.frame.contains(x) }
        return near.min { abs($0.middle - x) < abs($1.middle - x) }?.grip ?? .playhead
    }
}

/// What sets a clip apart from the others.
private struct ClipMark: View {
    let speed: Double
    let isCurrent: Bool
    /// Touches the clip before it.
    let isSplit: Bool

    var body: some View {
        ZStack {
            Color.clear
            if isCurrent {
                RoundedRectangle(cornerRadius: Space.xs).strokeBorder(.white, lineWidth: 1.5).padding(3)
                    .shadow(color: .black.opacity(0.5), radius: 1)
            }
            if speed != 1 {
                Text(speed.times)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.7), in: .capsule)
                    .fixedSize()
            }
        }
        .overlay(alignment: .leading) {
            if isSplit { Rectangle().fill(.black).frame(width: 3).overlay { Rectangle().fill(.white).frame(width: 1) }.offset(x: -1.5) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension Double {
    /// How a speed is written: 2× or 1.5×.
    var times: String { "\(formatted(.number.precision(.fractionLength(0 ... 2))))×" }
}

extension TimeInterval {
    /// Minutes, seconds and tenths, as in 0:07.3.
    var tenths: String {
        Duration.seconds(self).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1)))
    }
}

struct TimelineScale {
    let width: CGFloat
    /// Room on each side, where the handles go when nothing is cut.
    let inset: CGFloat
    let duration: TimeInterval

    func x(_ seconds: TimeInterval) -> CGFloat {
        inset + (duration > 0 ? seconds / duration : 0) * max(0, width - inset * 2)
    }

    func seconds(_ x: CGFloat) -> TimeInterval {
        let length = width - inset * 2
        return length > 0 ? min(max((x - inset) / length, 0), 1) * duration : 0
    }
}

/// Apart from the timeline, because it moves with every frame.
private struct Playhead: View {
    let session: MovieSession
    let scale: TimelineScale

    var body: some View {
        Rectangle()
            .fill(.white)
            .frame(width: 2)
            .shadow(color: .black.opacity(0.6), radius: 1)
            .offset(x: scale.x(session.position) - 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
