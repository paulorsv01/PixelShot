import Foundation

/// What people made of a recording. The recording itself never changes, and every moment here is one of it.
public struct MovieEdit: Hashable, Sendable {
    /// A stretch of the recording that stays.
    public struct Clip: Codable, Hashable, Sendable {
        public fileprivate(set) var start: TimeInterval
        public fileprivate(set) var end: TimeInterval
        public fileprivate(set) var speed = 1.0

        /// How long it plays.
        public var length: TimeInterval { (end - start) / speed }
    }

    /// Shorter than this there is nothing to see, and the two ends would sit on top of each other.
    public static let shortest: TimeInterval = 0.2
    public static let speeds = [0.5, 1, 1.25, 1.5, 2, 4, 8]

    /// In order, without overlaps, and never empty.
    public private(set) var clips: [Clip]
    public var isMuted = false
    public var look = MovieLook()

    public init(keeping range: ClosedRange<TimeInterval>) {
        clips = [Clip(start: range.lowerBound, end: range.upperBound)]
    }

    /// Uses all of a recording as it is.
    public init(duration: TimeInterval) { self.init(keeping: 0 ... duration) }

    /// How long all of it plays.
    public var length: TimeInterval { clips.reduce(0) { $0 + $1.length } }
    public var start: TimeInterval { clips[0].start }
    public var end: TimeInterval { clips[clips.count - 1].end }

    /// Whether the finished movie is the recording itself. A cut that took nothing out changes nothing.
    public func changesNothing(of duration: TimeInterval) -> Bool {
        start < 0.01 && end > duration - 0.01 && gaps.isEmpty && clips.allSatisfy { $0.speed == 1 } && !isMuted && look.changesNothing
    }

    /// What was taken out between two clips.
    public var gaps: [ClosedRange<TimeInterval>] {
        zip(clips, clips.dropFirst()).compactMap { $0.end < $1.start ? $0.end ... $1.start : nil }
    }

    // MARK: - Moments

    /// The clip that plays at a moment. Where two of them touch, it is the second one.
    public func clip(at moment: TimeInterval) -> Int? {
        clips.lastIndex { $0.start <= moment && moment <= $0.end }
    }

    /// The moment itself, or the closest one that stays.
    public func nearestMoment(to moment: TimeInterval) -> TimeInterval {
        clips.map { min(max(moment, $0.start), $0.end) }.min { abs($0 - moment) < abs($1 - moment) } ?? start
    }

    /// What the finished movie shows after playing for this long.
    public func moment(playing time: TimeInterval) -> TimeInterval {
        var rest = max(time, 0)
        for clip in clips {
            if rest < clip.length { return clip.start + rest * clip.speed }
            rest -= clip.length
        }
        return end
    }

    /// How long the finished movie plays until a moment that stays.
    public func playedTime(at moment: TimeInterval) -> TimeInterval {
        guard let index = clip(at: moment) else { return playedTime(at: nearestMoment(to: moment)) }
        return clips[..<index].reduce(0) { $0 + $1.length } + (moment - clips[index].start) / clips[index].speed
    }

    // MARK: - Changes

    public func canSplit(at moment: TimeInterval) -> Bool {
        clip(at: moment).map { moment - clips[$0].start >= Self.shortest && clips[$0].end - moment >= Self.shortest } ?? false
    }

    /// Cuts without taking anything out, so that each side can be changed or removed by itself.
    public mutating func split(at moment: TimeInterval) {
        guard canSplit(at: moment), let index = clip(at: moment) else { return }
        var second = clips[index]
        second.start = moment
        clips[index].end = moment
        clips.insert(second, at: index + 1)
    }

    /// Something always stays.
    public mutating func remove(_ index: Int) {
        guard clips.count > 1 else { return }
        clips.remove(at: index)
    }

    /// Takes a stretch out of whatever stays. A piece that would be too short to see goes with it.
    mutating func cut(_ range: ClosedRange<TimeInterval>) {
        let rest = clips.flatMap { clip -> [Clip] in
            guard clip.start < range.upperBound, range.lowerBound < clip.end else { return [clip] }
            var (before, after) = (clip, clip)
            before.end = min(clip.end, range.lowerBound)
            after.start = max(clip.start, range.upperBound)
            return [before, after].filter { $0.end - $0.start >= Self.shortest }
        }
        if !rest.isEmpty { clips = rest }
    }

    public mutating func setSpeed(_ speed: Double, of index: Int) { clips[index].speed = speed }

    /// Goes as far as the clip before it and never past its own end.
    public mutating func moveStart(of index: Int, to moment: TimeInterval) {
        let first = index > 0 ? clips[index - 1].end : 0
        clips[index].start = max(min(moment, clips[index].end - Self.shortest), first)
    }

    public mutating func moveEnd(of index: Int, to moment: TimeInterval, duration: TimeInterval) {
        let last = index < clips.count - 1 ? clips[index + 1].start : duration
        clips[index].end = min(max(moment, clips[index].start + Self.shortest), last)
    }
}

extension MovieEdit: Codable {
    private enum CodingKeys: CodingKey {
        case clips, isMuted, look
    }

    public init(from decoder: any Decoder) throws {
        // Until 0.4 a recording could only be trimmed, and its record has nothing but the two ends.
        if let range = try? decoder.singleValueContainer().decode(ClosedRange<TimeInterval>.self) {
            self = MovieEdit(keeping: range)
            return
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        clips = try values.decode([Clip].self, forKey: .clips)
        guard !clips.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .clips, in: values, debugDescription: "Something has to stay.")
        }
        isMuted = try values.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        look = try values.decodeIfPresent(MovieLook.self, forKey: .look) ?? MovieLook()
    }
}
