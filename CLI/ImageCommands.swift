import ArgumentParser
import CoreGraphics
import Foundation
import PixelKit

struct ImageCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "image",
        abstract: "Measure, compare and annotate image files. Works without the app.",
        subcommands: [Measure.self, Compare.self, Annotate.self]
    )

    struct Measure: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Find the size of a gap or of an object.",
            discussion: """
            Examples:
              pixelshot image measure --input shot.png --at 120,80
              pixelshot image measure --input shot.png --around 20,40,300,120 --json
            """
        )
        @Option(name: [.short, .long], help: "Image file. Use - for stdin.") var input: String
        @Option(help: "Measure the free space around a point, as x,y.") var at: PixelPoint?
        @Option(help: "Measure the object inside a rectangle, as x,y,width,height.") var around: PixelRect?
        @Option(help: "How different a colour must be to count as an edge, from 2 to 80.")
        var tolerance = EdgeDetector.defaultTolerance
        @OptionGroup var format: OutputOptions

        func validate() throws {
            guard (at == nil) != (around == nil) else { throw ValidationError("Pass either --at or --around.") }
            guard EdgeDetector.toleranceRange.contains(tolerance) else { throw ValidationError("--tolerance goes from 2 to 80.") }
        }

        func run() throws {
            let detector = try EdgeDetector(buffer: Image(input).buffer(), tolerance: tolerance)
            let rect = if let at {
                detector.span(at: at)?.rect
            } else {
                around.flatMap { detector.object(in: $0) }
            }
            guard let rect else {
                throw Failure(at == nil ? "Nothing stands out in that area. Try a lower --tolerance." : "That point is outside the image.")
            }
            if format.json { return try Console.json(rect) }
            print("\(rect.width)x\(rect.height) at \(rect.x),\(rect.y)")
        }
    }

    struct Compare: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Find where two images of the same size differ. Exits with 2 when they do.",
            discussion: "Example:\n  pixelshot image compare --input before.png --with after.png --output diff.png"
        )
        @Option(name: [.short, .long], help: "First image. Use - for stdin.") var input: String
        @Option(help: "Second image.") var with: String
        @Option(help: "Ignore differences up to this much per channel, from 0 to 255.") var tolerance = 0
        @Option(name: [.short, .long], help: "Write an image with the differences in red.") var output: String?
        @OptionGroup var format: OutputOptions

        private struct Result: Encodable {
            let isEqual: Bool
            let differentPixels: Int
            let totalPixels: Int
            let bounds: PixelRect?
        }

        func validate() throws {
            guard (0 ... 255).contains(tolerance) else { throw ValidationError("--tolerance goes from 0 to 255.") }
            if output == "-" { throw ValidationError("--output needs a file, because the result goes to stdout.") }
        }

        func run() throws {
            let first = try Image(input)
            let second = try Image(with)
            guard let comparison = try ImageComparison(first.buffer(), second.buffer(), tolerance: tolerance) else {
                throw Failure("The images have different sizes: \(first.size) and \(second.size).")
            }
            if let output, let overlay = comparison.overlay.makeImage(colorSpace: first.image.colorSpace) {
                try Console.write(ImageFile.png(overlay, scale: first.scale), to: output)
            }
            if format.json {
                try Console.json(Result(
                    isEqual: comparison.bounds == nil, differentPixels: comparison.differentPixels,
                    totalPixels: comparison.totalPixels, bounds: comparison.bounds
                ))
            } else if let bounds = comparison.bounds {
                print("\(comparison.differentPixels) of \(comparison.totalPixels) pixels differ, inside \(bounds.width)x\(bounds.height) at \(bounds.x),\(bounds.y)")
            } else {
                print("The images are equal.")
            }
            if comparison.bounds != nil { throw Exit.differs }
        }
    }

    struct Annotate: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Draw annotations on an image.",
            discussion: """
            Example:
              echo '[{"type": "arrow", "from": [10, 10], "to": [80, 40]}]' |
                pixelshot image annotate --input shot.png --annotations - --output out.png

            Annotations are a JSON list. Each one has a "type" and its fields:
              arrow, line, distance           "from": [x, y], "to": [x, y]
              rectangle, ellipse, highlight,
              redaction, spotlight, bounds    "rect": [x, y, width, height]
              text                            "text": "…", "at": [x, y]
              counter                         "number": 1, "at": [x, y]
              freehand                        "points": [[x, y], …]
              guide                           "axis": "horizontal", "position": y

            All of them also take "color", "lineWidth" and "filled". Colours are
            red, orange, yellow, green, blue, purple, black and white.
            """
        )
        @Option(name: [.short, .long], help: "Image file. Use - for stdin.") var input: String
        @Option(help: "JSON file with the annotations. Use - for stdin.") var annotations: String
        @Option(name: [.short, .long], help: "Where to write the PNG. Use - for stdout.") var output: String
        @Option(help: "Backdrop colour: none, windowColor or transparent.") var backdrop = Backdrop.Fill.none
        @Option(help: "Pixels per point, for the size of lines and labels. Defaults to what the file says, which is 1 for most phone screenshots.")
        var scale: Double?

        func validate() throws {
            if let scale, !(0.5 ... 8).contains(scale) { throw ValidationError("--scale goes from 0.5 to 8.") }
            if input == "-", annotations == "-" { throw ValidationError("Only one of --input and --annotations can be stdin.") }
            guard !Backdrop(fill: backdrop).usesWallpaper else { throw ValidationError("The wallpaper is only available in the app.") }
        }

        func run() throws {
            let image = try Image(input)
            let layers: [Layer]
            do {
                layers = try JSONDecoder().decode([Annotation].self, from: Console.read(annotations)).map(\.layer)
            } catch let error as DecodingError {
                throw Failure("Can't read the annotations. \(error.explanation)\n  See the format with: pixelshot image annotate --help")
            }
            let document = ShotDocument(layers: layers, backdrop: Backdrop(fill: backdrop))
            let scale = scale.map { CGFloat($0) } ?? image.scale
            guard let result = ShotRenderer(scale: scale).render(image.image, document: document) else {
                throw ImageFileError.encodingFailed
            }
            try Console.write(ImageFile.png(result, scale: scale), to: output)
            if output != "-" { print("path: \(output)") }
        }
    }
}

private struct Image {
    let image: CGImage
    let scale: CGFloat

    init(_ path: String) throws {
        let data = try Console.read(path)
        guard let image = ImageFile.decode(data) else { throw Failure("Not an image: \(path)") }
        self.image = image
        scale = ImageFile.scale(of: data)
    }

    var size: String { "\(image.width)x\(image.height)" }

    func buffer() throws -> PixelBuffer {
        guard let buffer = PixelBuffer(image) else { throw Failure("Can't read the pixels of this image.") }
        return buffer
    }
}

private extension DecodingError {
    var explanation: String {
        switch self {
        case let .dataCorrupted(context), let .keyNotFound(_, context), let .typeMismatch(_, context), let .valueNotFound(_, context):
            let place = context.codingPath.map { $0.intValue.map { "item \($0 + 1)" } ?? "\"\($0.stringValue)\"" }.joined(separator: ", ")
            return place.isEmpty ? context.debugDescription : "In \(place): \(context.debugDescription)"
        @unknown default: return localizedDescription
        }
    }
}

extension Backdrop.Fill: @retroactive ExpressibleByArgument {}

extension PixelPoint: @retroactive ExpressibleByArgument {
    public init?(argument: String) {
        let numbers = argument.split(separator: ",", omittingEmptySubsequences: false).map { Int($0) }
        guard numbers.count == 2, let x = numbers[0], let y = numbers[1] else { return nil }
        self.init(x: x, y: y)
    }
}

extension PixelRect: @retroactive ExpressibleByArgument {
    public init?(argument: String) {
        let numbers = argument.split(separator: ",", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard numbers.count == 4, numbers[2] > 0, numbers[3] > 0 else { return nil }
        self.init(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }
}
