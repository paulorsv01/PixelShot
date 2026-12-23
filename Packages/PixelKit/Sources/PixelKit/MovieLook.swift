import CoreGraphics
import Foundation

/// How the pictures of a finished movie differ from what was recorded. Everything is in pixels of the recording.
public struct MovieLook: Hashable, Sendable {
    /// The part that stays. Nil is all of it.
    public var crop: PixelRect?
    /// What is around it.
    public var backdrop = Backdrop()
    /// In order, and never two at the same time.
    public internal(set) var zooms: [MovieZoom] = []
    /// The last one is on top.
    public internal(set) var covers: [MovieCover] = []
    /// In order, and never two at the same time.
    public internal(set) var captions: [MovieCaption] = []
    /// Without it they are only there for a file of their own.
    public var showsCaptions = true
    /// For when something at the bottom has to stay in sight.
    public var hasCaptionsOnTop = false

    public init() {}

    public var changesNothing: Bool { changesNoPicture && captions.isEmpty }
    /// Whether every picture is the one that was recorded.
    var changesNoPicture: Bool { crop == nil && backdrop.fill == .none && zooms.isEmpty && covers.isEmpty && !hasVisibleCaptions }
    private var hasVisibleCaptions: Bool { showsCaptions && !captions.isEmpty }

    /// Whether something happens between two pictures of the recording, which only has one when the screen changed.
    var needsEveryFrame: Bool { !zooms.isEmpty || hasVisibleCaptions || covers.contains { $0.start > 0 || $0.end != nil } }

    /// Changes one, if it is still there.
    public mutating func changeZoom(_ id: MovieZoom.ID, _ change: (inout MovieZoom) -> Void) {
        zooms.firstIndex { $0.id == id }.map { change(&zooms[$0]) }
    }

    public mutating func removeZoom(_ id: MovieZoom.ID) { zooms.removeAll { $0.id == id } }
    public mutating func setZooms(_ zooms: [MovieZoom]) { self.zooms = zooms.sorted { $0.start < $1.start } }

    /// What every zoom comes from and goes back to.
    public func whole(width: Int, height: Int) -> CGRect {
        let picture = CGRect(x: 0, y: 0, width: width, height: height)
        return crop?.cgRect.intersection(picture) ?? picture
    }

    public func path(width: Int, height: Int, pointer: PointerTrack?) -> ZoomPath {
        ZoomPath(zooms, in: whole(width: width, height: height), of: CGSize(width: width, height: height), pointer: pointer)
    }

    /// Where the picture goes in the finished movie.
    public func layout(width: Int, height: Int, scale: CGFloat) -> ShotRenderer.Layout {
        ShotRenderer(scale: scale).layout(imageWidth: width, imageHeight: height, document: ShotDocument(crop: crop, backdrop: backdrop))
    }

    /// The size of the finished movie. Encoders only take even numbers.
    public func size(width: Int, height: Int, scale: CGFloat) -> CGSize {
        layout(width: width, height: height, scale: scale).canvas.even
    }
}

extension CGSize {
    var even: CGSize { CGSize(width: max(2, (width / 2).rounded(.down) * 2), height: max(2, (height / 2).rounded(.down) * 2)) }
}

extension MovieLook: Codable {
    private enum CodingKeys: CodingKey {
        case crop, backdrop, zooms, covers, captions, showsCaptions, hasCaptionsOnTop
    }

    /// What is missing wasn't there yet when it was stored.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        crop = try values.decodeIfPresent(PixelRect.self, forKey: .crop)
        backdrop = try values.decodeIfPresent(Backdrop.self, forKey: .backdrop) ?? Backdrop()
        zooms = try values.decodeIfPresent([MovieZoom].self, forKey: .zooms) ?? []
        covers = try values.decodeIfPresent([MovieCover].self, forKey: .covers) ?? []
        captions = try values.decodeIfPresent([MovieCaption].self, forKey: .captions) ?? []
        showsCaptions = try values.decodeIfPresent(Bool.self, forKey: .showsCaptions) ?? true
        hasCaptionsOnTop = try values.decodeIfPresent(Bool.self, forKey: .hasCaptionsOnTop) ?? false
    }
}
