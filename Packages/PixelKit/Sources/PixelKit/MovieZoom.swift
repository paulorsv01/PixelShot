import CoreGraphics
import Foundation

/// A stretch of a recording in which the picture comes closer.
public struct MovieZoom: Codable, Hashable, Identifiable, Sendable {
    public private(set) var id = UUID()
    public internal(set) var start: TimeInterval
    public internal(set) var end: TimeInterval
    /// How much larger everything gets.
    public var scale: CGFloat = 2
    /// The middle of what it shows, in pixels of the recording. Nil follows the pointer.
    public var center: CGPoint?

    /// How long it takes to get there, and to go back.
    public static let ramp: TimeInterval = 0.7
    /// There has to be something to see between going there and coming back.
    public static let shortest: TimeInterval = 1
    public static let scales: ClosedRange<CGFloat> = 1.25 ... 4
}

extension MovieLook {
    /// Where a new one fits, starting at a moment. Nil when others leave no room.
    public func room(forZoomAt moment: TimeInterval, duration: TimeInterval) -> ClosedRange<TimeInterval>? {
        guard !zooms.contains(where: { $0.start <= moment && moment < $0.end }) else { return nil }
        let end = min(moment + 3, zooms.first { $0.start > moment }?.start ?? duration, duration)
        let start = max(min(moment, end - MovieZoom.shortest), zooms.last { $0.end <= moment }?.end ?? 0)
        return end - start >= MovieZoom.shortest ? start ... end : nil
    }

    public mutating func addZoom(at moment: TimeInterval, duration: TimeInterval) -> MovieZoom.ID? {
        guard let room = room(forZoomAt: moment, duration: duration) else { return nil }
        let zoom = MovieZoom(start: room.lowerBound, end: room.upperBound)
        zooms.append(zoom)
        zooms.sort { $0.start < $1.start }
        return zoom.id
    }

    /// Keeps its length and stops at the others.
    public mutating func moveZoom(_ id: MovieZoom.ID, to start: TimeInterval, duration: TimeInterval) {
        guard let index = zooms.firstIndex(where: { $0.id == id }) else { return }
        let length = zooms[index].end - zooms[index].start
        zooms[index].start = max(before(index), min(start, after(index, duration) - length))
        zooms[index].end = zooms[index].start + length
    }

    public mutating func startZoom(_ id: MovieZoom.ID, at moment: TimeInterval) {
        guard let index = zooms.firstIndex(where: { $0.id == id }) else { return }
        zooms[index].start = max(before(index), min(moment, zooms[index].end - MovieZoom.shortest))
    }

    public mutating func endZoom(_ id: MovieZoom.ID, at moment: TimeInterval, duration: TimeInterval) {
        guard let index = zooms.firstIndex(where: { $0.id == id }) else { return }
        zooms[index].end = min(after(index, duration), max(moment, zooms[index].start + MovieZoom.shortest))
    }

    private func before(_ index: Int) -> TimeInterval { index > 0 ? zooms[index - 1].end : 0 }
    private func after(_ index: Int, _ duration: TimeInterval) -> TimeInterval { index < zooms.count - 1 ? zooms[index + 1].start : duration }
}

/// Which part of a recording is shown at each moment, in its pixels from the top-left.
public struct ZoomPath: Sendable {
    private let whole: CGRect
    private let zooms: [MovieZoom]
    /// For each zoom that follows the pointer, the middle of the picture at every step since it got there.
    private var followed: [MovieZoom.ID: [CGPoint]] = [:]

    private static let step: TimeInterval = 1.0 / 60
    /// The pointer moves freely in this part of the picture around its middle. Following every move would never stand still.
    private static let calm: CGFloat = 0.5
    /// How long it takes to catch up with most of what the pointer went.
    private static let lag: TimeInterval = 0.25

    /// `whole` is what is shown without any zoom.
    public init(_ zooms: [MovieZoom], in whole: CGRect, of size: CGSize, pointer: PointerTrack?) {
        self.whole = whole
        self.zooms = zooms
        for zoom in zooms where zoom.center == nil {
            followed[zoom.id] = Self.follow(pointer, during: zoom, showing: view(of: zoom, around: .zero).size, in: whole, of: size)
        }
    }

    public func view(at moment: TimeInterval) -> CGRect {
        guard let index = zooms.firstIndex(where: { $0.start <= moment && moment < $0.end }) else { return whole }
        let zoom = zooms[index]
        let ramp = min(MovieZoom.ramp, (zoom.end - zoom.start) / 2)
        // From one zoom into the next one, without going all the way back.
        let isAfterAnother = index > 0 && zooms[index - 1].end == zoom.start
        let isBeforeAnother = index < zooms.count - 1 && zooms[index + 1].start == zoom.end
        let start = isAfterAnother ? closeView(of: zooms[index - 1], at: zoom.start) : whole
        let arriving = start.mixed(with: closeView(of: zoom, at: moment), part: Self.gentle((moment - zoom.start) / ramp))
        return isBeforeAnother ? arriving : whole.mixed(with: arriving, part: Self.gentle((zoom.end - moment) / ramp))
    }

    /// What a zoom shows once it got there.
    public func closeView(of zoom: MovieZoom, at moment: TimeInterval) -> CGRect {
        if let center = zoom.center { return view(of: zoom, around: center) }
        let steps = followed[zoom.id] ?? []
        let step = Int(((moment - zoom.start - MovieZoom.ramp) / Self.step).rounded())
        return view(of: zoom, around: steps.isEmpty ? CGPoint(x: whole.midX, y: whole.midY) : steps[min(max(step, 0), steps.count - 1)])
    }

    private func view(of zoom: MovieZoom, around center: CGPoint) -> CGRect {
        let size = CGSize(width: whole.width / zoom.scale, height: whole.height / zoom.scale)
        return CGRect(
            x: min(max(center.x - size.width / 2, whole.minX), whole.maxX - size.width),
            y: min(max(center.y - size.height / 2, whole.minY), whole.maxY - size.height), width: size.width, height: size.height
        )
    }

    private static func follow(
        _ pointer: PointerTrack?, during zoom: MovieZoom, showing view: CGSize, in whole: CGRect, of size: CGSize
    ) -> [CGPoint] {
        func pointed(at time: TimeInterval) -> CGPoint? { pointer?.place(at: time).map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) } }
        let arrival = zoom.start + MovieZoom.ramp
        guard var center = pointed(at: arrival) else { return [] }
        let room = whole.insetBy(dx: view.width / 2, dy: view.height / 2)
        func kept(_ point: CGPoint) -> CGPoint { CGPoint(x: min(max(point.x, room.minX), room.maxX), y: min(max(point.y, room.minY), room.maxY)) }
        center = kept(center)
        let part = 1 - exp(-step / lag)
        let free = CGSize(width: view.width / 2 * calm, height: view.height / 2 * calm)
        return stride(from: arrival, through: max(zoom.end, arrival), by: step).map { time in
            guard let point = pointed(at: time) else { return center }
            let wanted = kept(CGPoint(
                x: min(max(center.x, point.x - free.width), point.x + free.width), y: min(max(center.y, point.y - free.height), point.y + free.height)
            ))
            center.x += (wanted.x - center.x) * part
            center.y += (wanted.y - center.y) * part
            return center
        }
    }

    /// Starts and ends without a jerk.
    private static func gentle(_ part: Double) -> CGFloat {
        let part = min(max(part, 0), 1)
        return part * part * (3 - 2 * part)
    }
}

extension CGRect {
    func mixed(with other: CGRect, part: CGFloat) -> CGRect {
        func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * part }
        return CGRect(
            x: mix(minX, other.minX), y: mix(minY, other.minY), width: mix(width, other.width), height: mix(height, other.height)
        )
    }
}
