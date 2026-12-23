import CoreGraphics

/// What an area is held to while it is chosen, for a picture that has to fit somewhere.
struct AreaShape: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case free, wide, square, tall
        /// Exact pixels. The area follows the pointer and a click takes it.
        case size
    }

    var kind = Kind.free
    var width = 1280
    var height = 720

    /// The width of the area for each pixel of its height.
    var ratio: Double? {
        switch kind {
        case .free, .size: nil
        case .wide: 16 / 9
        case .square: 1
        case .tall: 9 / 16
        }
    }

    var size: (width: Int, height: Int)? { kind == .size ? (max(width, 16), max(height, 16)) : nil }
}
