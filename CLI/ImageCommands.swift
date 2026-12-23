import ArgumentParser
import CoreGraphics
import Foundation
import PixelKit

struct ImageCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "image",
        abstract: "Measure, read, compare, annotate and join image files. Works without the app.",
        subcommands: [Measure.self, Color.self, Text.self, Private.self, Compare.self, Annotate.self, Join.self]
    )

    struct Measure: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Find the size of a gap or of an object.",
            discussion: """
            Examples:
              pixelshot image measure --input shot.png --at 120,80
              pixelshot image measure --input shot.png --around 20,40,300,120 --json
              pixelshot image measure --input shot.png --at 120,80 --sensitivity high
            """
        )
        @Option(name: [.short, .long], help: "Image file. Use - for stdin.") var input: String
        @Option(help: "Measure the free space around a point, as x,y.") var at: PixelPoint?
        @Option(help: "Measure the object inside a rectangle, as x,y,width,height.") var around: PixelRect?
        @Option(help: "How faint an edge still counts: low (clear edges only), medium (default) or high (faint borders and hairlines too).")
        var sensitivity: EdgeDetector.Sensitivity?
        @Option(help: "Exact per-channel color difference that counts as an edge, from 2 to 80, instead of --sensitivity.")
        var tolerance: Int?
        @OptionGroup var format: OutputOptions

        func validate() throws {
            guard (at == nil) != (around == nil) else { throw ValidationError("Pass either --at or --around.") }
            guard sensitivity == nil || tolerance == nil else { throw ValidationError("Pass either --sensitivity or --tolerance.") }
            if let tolerance {
                guard EdgeDetector.toleranceRange.contains(tolerance) else { throw ValidationError("--tolerance goes from 2 to 80.") }
            }
        }

        func run() throws {
            let buffer = try Image(input).buffer()
            let detector = if let tolerance {
                EdgeDetector(buffer: buffer, tolerance: tolerance)
            } else {
                EdgeDetector(buffer: buffer, sensitivity: sensitivity ?? .medium)
            }
            let rect = if let at {
                detector.span(at: at)?.rect
            } else {
                around.flatMap { detector.object(in: $0) }
            }
            guard let rect else {
                throw Failure(at == nil ? "Nothing stands out in that area. Try --sensitivity high or a lower --tolerance." : "That point is outside the image.")
            }
            if format.json { return try Console.json(rect) }
            print("\(rect.width)x\(rect.height) at \(rect.x),\(rect.y)")
        }
    }

    struct Color: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Find the color of a pixel, or how well something reads on what is behind it.",
            discussion: """
            Examples:
              pixelshot image color --input shot.png --at 120,80
              pixelshot image color --input shot.png --around 20,40,300,24 --json

            With --around it takes the most common color as the background and the
            one that stands out most from it as the text. The level is the one of
            WCAG 2: AAA, AA, AA large (24 px, icons and controls) or fail.

            Colors are in sRGB, as in a style sheet, whatever display they came from.
            """
        )
        @Option(name: [.short, .long], help: "Image file. Use - for stdin.") var input: String
        @Option(help: "The color of a pixel, as x,y.") var at: PixelPoint?
        @Option(help: "The contrast inside a rectangle, as x,y,width,height.") var around: PixelRect?
        @OptionGroup var format: OutputOptions

        private struct Sample: Encodable { let color: PixelColor }

        private struct Result: Encodable {
            let foreground: PixelColor
            let background: PixelColor
            let ratio: Double
            let level: Contrast.Level
        }

        func validate() throws {
            guard (at == nil) != (around == nil) else { throw ValidationError("Pass either --at or --around.") }
        }

        func run() throws {
            let image = try Image(input)
            let buffer = try image.buffer()
            if let at {
                guard let color = buffer.color(at: at) else { throw Failure("That point is outside the image, which is \(image.size).") }
                return format.json ? try Console.json(Sample(color: color)) : print(color.hex)
            }
            guard let contrast = around.flatMap({ buffer.contrast(of: $0) }) else {
                throw Failure("There is only one color in that area, or it is outside the image, which is \(image.size).")
            }
            if format.json {
                return try Console.json(Result(
                    foreground: contrast.foreground, background: contrast.background,
                    ratio: (contrast.ratio * 100).rounded(.down) / 100, level: contrast.level
                ))
            }
            print("\(contrast.foreground.hex) on \(contrast.background.hex), \(contrast.label), \(contrast.level.rawValue)")
        }
    }

    struct Compare: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Find where two images of the same size differ. Exits with 2 when they do.",
            discussion: """
            Example:
              pixelshot image compare --input before.png --with after.png --output diff.png

            It lists one rectangle for each thing that changed. What is close
            together counts as one thing.
            """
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
            let regions: [PixelRect]
        }

        func validate() throws {
            guard (0 ... 255).contains(tolerance) else { throw ValidationError("--tolerance goes from 0 to 255.") }
            if output == "-" { throw ValidationError("--output needs a file, because the result goes to stdout.") }
        }

        func run() throws {
            let first = try Image(input)
            let second = try Image(with)
            guard let comparison = try ImageComparison(first.buffer(), second.buffer(colorSpace: first.image.colorSpace), tolerance: tolerance) else {
                throw Failure("The images have different sizes: \(first.size) and \(second.size).")
            }
            if let output, let overlay = comparison.overlay.makeImage(colorSpace: first.image.colorSpace) {
                try Console.write(overlay, scale: first.scale, to: output)
            }
            if format.json {
                try Console.json(Result(
                    isEqual: comparison.bounds == nil, differentPixels: comparison.differentPixels,
                    totalPixels: comparison.totalPixels, bounds: comparison.bounds, regions: comparison.regions
                ))
            } else if let bounds = comparison.bounds {
                print("\(comparison.differentPixels) of \(comparison.totalPixels) pixels differ, inside \(bounds.width)x\(bounds.height) at \(bounds.x),\(bounds.y)")
                if comparison.regions.count > 1 {
                    for region in comparison.regions { print("  \(region.width)x\(region.height) at \(region.x),\(region.y)") }
                }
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
              echo '[{"id": "save", "type": "rectangle", "rect": [60, 20, 90, 30]},
                     {"type": "arrow", "to": "save", "label": "Cut off"}]' |
                pixelshot image annotate --input shot.png --annotations - --output out.png

            Annotations are a JSON list. Each one has a "type" and its fields:
              arrow, line                     "from": [x, y], "to": [x, y]
              rectangle, ellipse, highlight,
              redaction, spotlight, bounds    "rect": [x, y, width, height]
              loupe                           "rect": [x, y, width, height], "at": [x, y],
                                              "zoom": 2
              text                            "text": "…", "at": [x, y], "width": 200
              counter                         "at": [x, y], "number": 1
              distance                        "from": [x, y], "to": [x, y]
              freehand                        "points": [[x, y], …]
              guide                           "axis": "horizontal", "position": y

            An arrow or a line with a "bend" goes around something: 0.3 to the left of
            its way and -0.3 to the right, for the distance between its ends.

            A loupe shows what is in its "rect" larger, with its middle at "at", which
            is over the same place unless it says otherwise.

            A redaction is a mosaic of made-up blocks, with nothing left of what it
            covers. With "filled": true it is a black bar, and with "erased": true it
            looks like what is around it.

            Everything but a text takes a "label", a note that finds a free place
            next to it. An arrow with a label needs no "from": the note goes over
            a calm part of the picture and the arrow leaves from it.

            An "id" gives a name to an annotation. Arrows and lines can use it in
            "from" and "to" instead of a point, or {"id": "save", "at": [1, 0.5]}
            for a place inside of it, from 0 to 1. Later annotations with the same
            id replace the first one, and {"type": "delete", "id": "save"}
            removes it.

            All of them also take "color", "lineWidth", "filled" and "handDrawn".
            Colours are red, orange, yellow, green, blue, purple, black and white.
            A filled text is a note in that color. Without a "width", a text only
            breaks its lines at the edge of the picture. A counter without a
            "number" takes the next one.
            """
        )
        @Option(name: [.short, .long], help: "Image file. Use - for stdin.") var input: String
        @Option(help: "JSON file with the annotations. Use - for stdin.") var annotations: String
        @Option(name: [.short, .long], help: "Where to write the image. Use - for stdout.") var output: String
        @Option(help: "What is around the picture: none, windowColor, gradient or transparent.") var backdrop = Backdrop.Fill.none
        @Option(help: "Colors of a gradient: \(Backdrop.Gradient.allCases.map(\.rawValue).joined(separator: ", ")).") var gradient = Backdrop.Gradient.dusk
        @Option(help: "Pixels per point, for the size of lines and labels. Defaults to what the file says, which is 1 for most phone screenshots.")
        var scale: Double?

        func validate() throws {
            try Annotations.validate(scale: scale)
            if input == "-", annotations == "-" { throw ValidationError("Only one of --input and --annotations can be stdin.") }
            guard !Backdrop(fill: backdrop).usesWallpaper else { throw ValidationError("The wallpaper is only available in the app.") }
        }

        func run() throws {
            let image = try Image(input)
            let scale = scale.map { CGFloat($0) } ?? image.scale
            let renderer = ShotRenderer(scale: scale)
            var document = ShotDocument(backdrop: Backdrop(fill: backdrop, gradient: gradient))
            try document.apply(Annotations.read(annotations), to: image.image, renderer: renderer)
            guard let result = renderer.render(image.image, document: document) else { throw ImageFileError.encodingFailed }
            let canvas = CGRect(x: 0, y: 0, width: image.image.width, height: image.image.height)
            for problem in document.readingProblems(renderer: renderer, canvas: canvas) { Console.message("Warning: \(problem)") }
            try Console.write(result, scale: scale, to: output)
            if output != "-" { print("path: \(output)") }
        }
    }

    struct Join: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Put several images in one, side by side.",
            discussion: """
            Example:
              pixelshot image join --input cart.png pay.png done.png --output flow.png

            No image changes size. It lists where each one went, which is what
            annotations on the result need. What is between them is transparent.
            """
        )
        @Option(name: [.short, .long], parsing: .upToNextOption, help: "Image files, in order.") var input: [String]
        @Flag(help: "One below the other.") var stacked = false
        @Option(help: "Pixels between two images.") var spacing = 32
        @Option(name: [.short, .long], help: "Where to write the image.") var output: String
        @OptionGroup var format: OutputOptions

        private struct Result: Encodable {
            struct Picture: Encodable {
                let input: String
                let rect: PixelRect
            }

            let path: String
            let width: Int
            let height: Int
            let images: [Picture]
        }

        func validate() throws {
            guard input.count > 1 else { throw ValidationError("--input needs at least two images.") }
            guard input.count(where: { $0 == "-" }) < 2 else { throw ValidationError("Only one image can be stdin.") }
            guard spacing >= 0 else { throw ValidationError("--spacing can't be negative.") }
            if output == "-" { throw ValidationError("--output needs a file, because the result goes to stdout.") }
        }

        func run() throws {
            let images = try input.map(Image.init)
            let joined = JoinedPicture(images.map(\.image), isStacked: stacked, spacing: spacing)
            guard let picture = joined.render() else { throw Failure("The result would be too large.") }
            try Console.write(picture, scale: images.map(\.scale).max() ?? 1, to: output)
            let places = zip(input, joined.frames).map { Result.Picture(input: $0, rect: $1) }
            if format.json {
                try Console.json(Result(path: output, width: picture.width, height: picture.height, images: places))
            } else {
                print("path: \(output)")
                for place in places { print("  \(place.input): \(place.rect.width)x\(place.rect.height) at \(place.rect.x),\(place.rect.y)") }
            }
        }
    }
}

enum Annotations {
    static func read(_ path: String) throws -> [Annotation] {
        do {
            return try JSONDecoder().decode([Annotation].self, from: Console.read(path))
        } catch let error as DecodingError {
            let reason = if case let .typeMismatch(_, context) = error, context.codingPath.isEmpty {
                "Expected a list, such as [{\"type\": \"arrow\", …}]"
            } else {
                error.explanation
            }
            throw Failure("Can't read the annotations. \(reason)\n  See the format with: pixelshot image annotate --help")
        }
    }

    static func validate(scale: Double?) throws {
        if let scale, !(0.5 ... 8).contains(scale) { throw ValidationError("--scale goes from 0.5 to 8.") }
    }
}

struct Image {
    let image: CGImage
    let scale: CGFloat

    init(_ path: String) throws {
        let data = try Console.read(path)
        guard let image = ImageFile.decode(data) else { throw Failure("Not an image: \(path)") }
        self.image = image
        scale = ImageFile.scale(of: data)
    }

    var size: String { "\(image.width)x\(image.height)" }

    func buffer(colorSpace: CGColorSpace? = nil) throws -> PixelBuffer {
        guard let buffer = PixelBuffer(image, colorSpace: colorSpace) else { throw Failure("Can't read the pixels of this image.") }
        return buffer
    }
}

private extension DecodingError {
    var explanation: String {
        func explain(_ context: Context, _ reason: String) -> String {
            let place = context.codingPath.map { $0.intValue.map { "item \($0 + 1)" } ?? "\"\($0.stringValue)\"" }.joined(separator: ", ")
            return place.isEmpty ? reason : "In \(place): \(reason)"
        }
        switch self {
        case let .keyNotFound(key, context): return explain(context, "\"\(key.stringValue)\" is missing")
        case let .dataCorrupted(context), let .typeMismatch(_, context), let .valueNotFound(_, context):
            return explain(context, context.debugDescription)
        @unknown default: return localizedDescription
        }
    }
}

extension Backdrop.Fill: @retroactive ExpressibleByArgument {}
extension Backdrop.Gradient: @retroactive ExpressibleByArgument {}
extension EdgeDetector.Sensitivity: @retroactive ExpressibleByArgument {}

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
