import CoreGraphics
import Foundation

/// How the picture of the camera sits in a recording. The same numbers place it on the screen and in a movie.
public struct CameraLook: Codable, Hashable, Sendable {
    public enum Shape: String, Codable, CaseIterable, Sendable {
        case circle, rectangle
    }

    public enum Size: String, Codable, CaseIterable, Sendable {
        case small, medium, large
    }

    public var shape = Shape.circle
    public var size = Size.medium
    /// The way people see themselves in a mirror. Without it, what they hold up can be read.
    public var isMirrored = true
    /// Where it is in the room around it: from 0 to 1, from the top-left. This way it stays in its corner of any area.
    public private(set) var position = CGPoint(x: 1, y: 1)

    public init() {}

    /// Inside the recorded area, in points from the top-left.
    public func frame(in area: CGSize) -> CGRect {
        let room = room(in: area)
        return CGRect(
            origin: CGPoint(x: room.minX + room.width * position.x, y: room.minY + room.height * position.y), size: size(in: area)
        )
    }

    /// Goes as far as the area allows, so that nobody loses it outside of what is recorded.
    public mutating func move(to origin: CGPoint, in area: CGSize) {
        let room = room(in: area)
        func part(_ value: CGFloat, _ start: CGFloat, _ length: CGFloat) -> CGFloat {
            length > 0 ? min(max((value - start) / length, 0), 1) : 1
        }
        position = CGPoint(x: part(origin.x, room.minX, room.width), y: part(origin.y, room.minY, room.height))
    }

    /// The radius of the corners as a part of the shorter side.
    public var roundness: CGFloat { shape == .circle ? 0.5 : 0.12 }

    /// Where the origin can be.
    private func room(in area: CGSize) -> CGRect {
        let (margin, size) = (margin(in: area), size(in: area))
        return CGRect(
            x: margin, y: margin,
            width: max(area.width - margin * 2 - size.width, 0), height: max(area.height - margin * 2 - size.height, 0)
        )
    }

    private func margin(in area: CGSize) -> CGFloat { min(max(min(area.width, area.height) * 0.03, 8), 24).rounded() }

    private func size(in area: CGSize) -> CGSize {
        let part: CGFloat = switch size {
        case .small: 0.18
        case .medium: 0.27
        case .large: 0.42
        }
        let ratio: CGFloat = shape == .circle ? 1 : 4 / 3
        let margin = margin(in: area)
        // A face smaller than this says nothing, unless there is no room for more.
        let height = min(max(min(area.width, area.height) * part, 88), area.height - margin * 2, (area.width - margin * 2) / ratio)
        return CGSize(width: max(height * ratio, 1).rounded(), height: max(height, 1).rounded())
    }
}

/// Where the camera was during a recording, for a movie that gets it afterwards.
public struct CameraTrack: Hashable, Sendable {
    public struct Placement: Hashable, Sendable {
        /// In parts of the movie, from the top-left.
        public var frame: CGRect
        public var roundness: CGFloat
        public var opacity: CGFloat
        public var isMirrored: Bool

        public init(frame: CGRect, roundness: CGFloat, opacity: CGFloat = 1, isMirrored: Bool) {
            self.frame = frame
            self.roundness = roundness
            self.opacity = opacity
            self.isMirrored = isMirrored
        }

        func mixed(with other: Placement, part: CGFloat) -> Placement {
            func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * part }
            return Placement(
                frame: CGRect(
                    x: mix(frame.minX, other.frame.minX), y: mix(frame.minY, other.frame.minY),
                    width: mix(frame.width, other.frame.width), height: mix(frame.height, other.frame.height)
                ),
                roundness: mix(roundness, other.roundness), opacity: mix(opacity, other.opacity), isMirrored: other.isMirrored
            )
        }
    }

    private struct Move: Hashable {
        let from: Placement
        let to: Placement
        let start: TimeInterval
        let duration: TimeInterval
    }

    private var moves: [Move] = []

    public init() {}

    /// Goes there from wherever it is at that moment, which can be halfway to another place.
    public mutating func move(to placement: Placement, at time: TimeInterval, over duration: TimeInterval = 0) {
        moves.append(Move(from: self.placement(at: time) ?? placement, to: placement, start: time, duration: duration))
    }

    /// Before the first move, the camera already is where that one leads.
    public func placement(at time: TimeInterval) -> Placement? {
        guard let move = moves.last(where: { $0.start <= time }) else { return moves.first?.to }
        guard move.duration > 0, time < move.start + move.duration else { return move.to }
        let part = (time - move.start) / move.duration
        // Starts and ends gently, like the window on the screen.
        return move.from.mixed(with: move.to, part: part * part * (3 - 2 * part))
    }
}
