import CoreGraphics
import Foundation

/// Where the pointer went during a recording, and where it clicked. Places are parts of the picture, from 0 to 1 and from the
/// top-left, so they stay right whatever the size of the movie.
public struct PointerTrack: Codable, Hashable, Sendable {
    public struct Sample: Hashable, Sendable {
        public let time: TimeInterval
        public let place: CGPoint
    }

    public private(set) var places: [Sample] = []
    public private(set) var clicks: [Sample] = []

    public init() {}

    public var isEmpty: Bool { places.isEmpty }

    /// Nothing outside of the picture counts, and neither does standing still.
    public mutating func note(_ place: CGPoint, clicked: Bool = false, at time: TimeInterval) {
        guard (0 ... 1).contains(place.x), (0 ... 1).contains(place.y) else { return }
        let sample = Sample(time: time, place: place)
        if places.last?.place != place { places.append(sample) }
        if clicked { clicks.append(sample) }
    }

    /// Where it was, or where it came in when that is still to happen.
    public func place(at time: TimeInterval) -> CGPoint? {
        var (low, high) = (0, places.count)
        while low < high {
            let middle = (low + high) / 2
            if places[middle].time <= time { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? places[low - 1].place : places.first?.place
    }

    /// Clicks closer together than this share a zoom, because going out and in again makes people dizzy.
    private static let together: TimeInterval = 3.5
    /// The picture is there before the click, and stays long enough to see what it did.
    private static let lead = MovieZoom.ramp + 0.2
    private static let tail = MovieZoom.ramp + 1

    /// One zoom for each group of clicks.
    public func zooms(duration: TimeInterval) -> [MovieZoom] {
        let groups = clicks.map(\.time).reduce(into: [ClosedRange<TimeInterval>]()) { groups, time in
            if let last = groups.last, time - last.upperBound < Self.together {
                groups[groups.count - 1] = last.lowerBound ... time
            } else {
                groups.append(time ... time)
            }
        }
        return groups.compactMap { group in
            let (start, end) = (max(0, group.lowerBound - Self.lead), min(duration, group.upperBound + Self.tail))
            return end - start >= MovieZoom.shortest ? MovieZoom(start: start, end: end) : nil
        }
    }
}

/// Three numbers instead of names around each of them, since there are thousands.
extension PointerTrack.Sample: Codable {
    public init(from decoder: any Decoder) throws {
        var values = try decoder.unkeyedContainer()
        time = try values.decode(Double.self)
        place = try CGPoint(x: values.decode(Double.self), y: values.decode(Double.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.unkeyedContainer()
        for number in [time, place.x, place.y] { try values.encode((number * 10000).rounded() / 10000) }
    }
}
