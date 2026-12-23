import CoreGraphics
import CoreImage
import Foundation

/// Hides a part of a recording. What is under it is not in the finished movie, and neither in the recording once it is kept.
public struct MovieCover: Codable, Hashable, Identifiable, Sendable {
    public private(set) var id = UUID()
    /// In pixels of the recording.
    public var area: PixelRect
    /// A black bar instead of made up blocks.
    public var isSolid: Bool
    public fileprivate(set) var start: TimeInterval = 0
    /// Nil until the end, so that no last picture is left out.
    public fileprivate(set) var end: TimeInterval?

    public func isShown(at moment: TimeInterval) -> Bool { start <= moment && moment < end ?? .infinity }

    /// `background` is what is under it at some moment, from which the blocks only take two colours.
    func picture(over background: CGImage?, index: Int, scale: CGFloat) -> CIImage {
        guard !isSolid, let context = CGContext(
            data: nil, width: area.width, height: area.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return CIImage(color: CIColor(cgColor: LayerColor.black.cgColor)).cropped(to: CGRect(x: 0, y: 0, width: area.width, height: area.height)) }
        let bounds = CGRect(x: 0, y: 0, width: area.width, height: area.height)
        Mosaic(area: bounds, scale: scale, index: index).draw(over: background.flatMap(PixelBuffer.init), in: context)
        return context.makeImage().map { CIImage(cgImage: $0) } ?? CIImage(color: .black).cropped(to: bounds)
    }
}

extension MovieLook {
    /// Covers all of the recording, because a moment that was missed is one too many.
    public mutating func addCover(_ area: PixelRect, isSolid: Bool) -> MovieCover.ID {
        let cover = MovieCover(area: area, isSolid: isSolid)
        covers.append(cover)
        return cover.id
    }

    public mutating func changeCover(_ id: MovieCover.ID, _ change: (inout MovieCover) -> Void) {
        covers.firstIndex { $0.id == id }.map { change(&covers[$0]) }
    }

    public mutating func removeCover(_ id: MovieCover.ID) { covers.removeAll { $0.id == id } }
    public mutating func removeCovers() { covers = [] }

    public mutating func startCover(_ id: MovieCover.ID, at moment: TimeInterval, duration: TimeInterval) {
        changeCover(id) { $0.start = max(0, min(moment, ($0.end ?? duration) - MovieEdit.shortest)) }
    }

    public mutating func endCover(_ id: MovieCover.ID, at moment: TimeInterval, duration: TimeInterval) {
        changeCover(id) { $0.end = moment >= duration - 0.05 ? nil : max(moment, $0.start + MovieEdit.shortest) }
    }

    /// Keeps its length.
    public mutating func moveCover(_ id: MovieCover.ID, to start: TimeInterval, duration: TimeInterval) {
        guard let cover = covers.first(where: { $0.id == id }) else { return }
        let length = (cover.end ?? duration) - cover.start
        changeCover(id) { $0.start = max(0, min(start, duration - length)) }
        endCover(id, at: (covers.first { $0.id == id }?.start ?? 0) + length, duration: duration)
    }

    /// The covers alone, for the recording to lose what is under them.
    public var onlyCovers: MovieLook {
        var look = MovieLook()
        look.covers = covers
        return look
    }
}
