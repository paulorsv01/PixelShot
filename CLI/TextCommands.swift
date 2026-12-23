import ArgumentParser
import CoreGraphics
import Foundation
import PixelKit

extension ImageCommand {
    struct Text: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Read what is written on an image, or find where it is.",
            discussion: """
            Examples:
              pixelshot image text --input shot.png
              pixelshot image text --input shot.png --find "Save changes"
              pixelshot image text --input shot.png --inside 0,80,640,400 --json

            Prints the text, with a tab between things on the same line, and then
            what QR codes and barcodes say. With
            --find or --json, every result has its rectangle, which can be used
            as the "rect" of an annotation. --find looks past case and accents
            and gives whole words. It exits with 1 when there is no match.

            macOS prepares its reader the first time, which can take a minute or two.
            """
        )
        @Option(name: [.short, .long], help: "Image file. Use - for stdin.") var input: String
        @Option(help: "Only where these words are.") var find: String?
        @Option(help: "Only inside a rectangle, as x,y,width,height.") var inside: PixelRect?
        @OptionGroup var format: OutputOptions

        func validate() throws {
            if find?.allSatisfy(\.isWhitespace) == true { throw ValidationError("--find needs some words.") }
        }

        func run() async throws {
            let all = try await Reading.text(of: Image(input).image)
            let text = inside.map(all.inside) ?? all
            guard let find else {
                if format.json { return try Console.json(text.lines.map { PictureText.Match(text: $0.text, rect: $0.rect) } + text.codes) }
                return text.isEmpty ? Console.message("Nothing is written there.") : print(text.string)
            }
            let matches = text.matches(find)
            guard !matches.isEmpty else {
                throw Failure("\"\(find)\" is not there. Everything that is: pixelshot image text --input \(input)")
            }
            if format.json { return try Console.json(matches) }
            for match in matches { print("\(match.rect.width)x\(match.rect.height) at \(match.rect.x),\(match.rect.y)\t\(match.text)") }
        }
    }
}

extension ImageCommand {
    struct Private: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Find what should be covered before sharing: e-mails, keys, phone numbers, cards.",
            discussion: """
            Examples:
              pixelshot image private --input shot.png
              pixelshot image private --input shot.png --json |
                pixelshot image annotate --input shot.png --annotations - --output safe.png

            With --json it prints the redactions for image annotate or show, with the
            same names as the list.

            It works by rules, so it misses what has no shape of its own, such as an
            amount or a message. --smart also asks Apple Intelligence, on this Mac.
            Either way, look at the picture before you share it.
            """
        )
        @Option(name: [.short, .long], help: "Image file. Use - for stdin.") var input: String
        @Flag(help: "Also ask Apple Intelligence, which has to be on.") var smart = false
        @Flag(help: "Also names of people, which are only a guess.") var names = false
        @OptionGroup var format: OutputOptions

        func run() async throws {
            if smart { try Self.checkAssistant() }
            let image = try Image(input).image
            let text = try await Reading.text(of: image)
            var found = PrivateData.detect(in: text)
            if smart {
                let result = try await PrivacyAssistant().find(in: text)
                found += result.items
                if result.unreadLines > 0 { Console.message("Apple Intelligence didn't look at \(result.unreadLines) lines. Read those yourself.") }
            }
            if names { found += PrivateData.people(in: text) }
            found = found.unique
            if found.isEmpty { Console.message("Nothing found, which is no promise. Look at the picture.") }
            if format.json { return try Console.json(found.redactions(in: PixelRect(x: 0, y: 0, width: image.width, height: image.height))) }
            for (name, item) in zip(found.names, found) {
                let places = item.rects.map { "\($0.width)x\($0.height) at \($0.x),\($0.y)" }.joined(separator: "; ")
                print([name, places, item.text].joined(separator: "\t"))
            }
        }

        private static func checkAssistant() throws {
            let way = "Without --smart, the rules still work."
            switch PrivacyAssistant.state {
            case .ready: return
            case .turnedOff: throw Failure("Apple Intelligence is off. Turn it on in System Settings. \(way)")
            case .preparing: throw Failure("macOS is still getting Apple Intelligence ready. Try again later. \(way)")
            case .unsupported: throw Failure("This Mac can't run Apple Intelligence. \(way)")
            }
        }
    }
}

enum Reading {
    static func text(of image: CGImage) async throws -> PictureText {
        let explanation = Task {
            try await Task.sleep(for: .seconds(4))
            Console.message("macOS is preparing its reader, which takes a minute or two the first time.")
        }
        defer { explanation.cancel() }
        return try await TextReader().read(image)
    }
}
