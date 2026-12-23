import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// The kinds of files a finished picture can be saved as. macOS reads WebP but doesn't write it.
public enum PictureFormat: String, Codable, CaseIterable, Hashable, Sendable {
    case png, jpeg, heic, avif

    /// By the ending of a file name.
    public init?(pathExtension: String) {
        switch pathExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "heic", "heif": self = .heic
        case "avif": self = .avif
        default: return nil
        }
    }

    public var type: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        case .avif: UTType("public.avif") ?? .heic
        }
    }

    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }

    /// Whether it gives up detail for a smaller file.
    public var isLossy: Bool { self != .png }
    var keepsTransparency: Bool { self != .jpeg }
}

/// What becomes of a picture on its way out of the app. The history always keeps every pixel.
public struct PictureOptions: Codable, Hashable, Sendable {
    public var format: PictureFormat
    /// From 0 to 1, for the formats that give up detail.
    public var quality: Double
    /// One pixel for each point of the screen, which is what a capture of a Retina display looks like elsewhere.
    public var isReduced: Bool

    public init(format: PictureFormat = .png, quality: Double = 0.85, isReduced: Bool = false) {
        self.format = format
        self.quality = quality
        self.isReduced = isReduced
    }
}

/// A finished picture, as pixels or as the file that the history already has.
public enum FinishedPicture: Sendable {
    case image(CGImage)
    case png(Data)

    public func file(scale: CGFloat, _ options: PictureOptions = PictureOptions()) throws -> Data {
        let isReduced = options.isReduced && scale > 1
        if case let .png(data) = self, options.format == .png, !isReduced { return data }
        var image = try image()
        if isReduced { image = try ImageFile.scaled(image, by: 1 / scale) }
        return try ImageFile.data(image, scale: isReduced ? 1 : scale, format: options.format, quality: options.quality)
    }

    private func image() throws -> CGImage {
        switch self {
        case let .image(image): return image
        case let .png(data):
            guard let image = ImageFile.decode(data) else { throw ImageFileError.encodingFailed }
            return image
        }
    }
}
