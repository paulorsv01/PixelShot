import CoreGraphics
import CoreImage
import Foundation
import Vision

/// A picture that somebody put on a capture.
public struct PastedPicture: Codable, Hashable, Sendable {
    public var frame: CGRect
    private let file: File

    private enum CodingKeys: String, CodingKey {
        case frame, file = "png"
    }

    /// Layers are copied and compared all the time, and this way none of that touches the file.
    private final class File: Codable, Hashable, Sendable {
        let png: Data
        let image: CGImage

        init(_ image: CGImage) throws {
            self.image = image
            png = try ImageFile.png(image, scale: 1)
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            png = try container.decode(Data.self)
            guard let image = ImageFile.decode(png) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a picture")
            }
            self.image = image
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(png)
        }

        static func == (one: File, other: File) -> Bool { one === other || one.png == other.png }
        func hash(into hasher: inout Hasher) { hasher.combine(png.count) }
    }

    public init(_ image: CGImage, frame: CGRect) throws {
        file = try File(image)
        self.frame = frame
    }

    /// Next to `center`, as large as it is meant to be seen, but never more than a part of what it goes on.
    /// `enlargement` is how many of the pixels there are one of its own.
    public init(_ image: CGImage, enlargement: CGFloat, center: CGPoint, in area: CGRect) throws {
        let width = CGFloat(image.width) * enlargement
        let height = CGFloat(image.height) * enlargement
        let fit = min(1, area.width * 0.6 / width, area.height * 0.6 / height)
        let size = CGSize(width: (width * fit).rounded(), height: (height * fit).rounded())
        let frame = CGRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(), width: size.width, height: size.height)
        // Pixels that the capture has no room for would only make the history larger.
        let excess = max(area.width, area.height) / CGFloat(max(image.width, image.height))
        try self.init(excess < 1 ? ImageFile.scaled(image, by: excess) : image, frame: frame.kept(inside: area))
    }

    public var image: CGImage { file.image }

    /// Without what is behind the people or things on it. Nil when nothing stands out.
    @concurrent public func withoutBackground() async throws -> PastedPicture? {
        let handler = ImageRequestHandler(image)
        guard let found = try await handler.perform(GenerateForegroundInstanceMaskRequest()) else { return nil }
        let buffer = try found.generateMaskedImage(for: found.allInstances, imageFrom: handler)
        let cut = CIImage(cvPixelBuffer: buffer)
        guard let image = CIContext().createCGImage(
            cut, from: cut.extent, format: .RGBA8, colorSpace: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)
        ) else { throw ImageFileError.encodingFailed }
        return try PastedPicture(image, frame: frame)
    }

    /// The corner opposite of the one that is held stays, and so does the shape.
    func pulled(corner index: Int, to point: CGPoint) -> PastedPicture {
        let fixed = frame.corners[(index + 2) % 4]
        let held = frame.corners[index]
        let scale = max(
            (point.x - fixed.x) / (held.x - fixed.x), (point.y - fixed.y) / (held.y - fixed.y), 16 / max(min(frame.width, frame.height), 1)
        )
        var picture = self
        picture.frame = CGRect(
            from: fixed, to: CGPoint(x: fixed.x + (held.x - fixed.x) * scale, y: fixed.y + (held.y - fixed.y) * scale)
        )
        return picture
    }
}

public extension ShotDocument {
    var pictures: [Layer] { layers.filter(\.isPicture) }

    /// Pictures are part of what everything else is drawn on, so they come first.
    mutating func settlePictures() {
        guard let last = layers.lastIndex(where: \.isPicture), layers[..<last].contains(where: { !$0.isPicture }) else { return }
        layers = pictures + layers.filter { !$0.isPicture }
    }
}

public extension ShotRenderer {
    /// The capture with the pictures on it, which is what gets measured, enlarged and covered.
    func pasting(_ layers: [Layer], onto image: CGImage) -> CGImage {
        let pictures = layers.compactMap { if case let .picture(picture) = $0.content { picture } else { nil } }
        guard !pictures.isEmpty, let context = makeContext(width: image.width, height: image.height, like: image) else { return image }
        drawImage(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), context: context)
        for picture in pictures { drawImage(picture.image, in: picture.frame, context: context) }
        return context.makeImage() ?? image
    }
}
