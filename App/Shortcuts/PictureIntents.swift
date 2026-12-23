import AppIntents
import CoreGraphics
import PixelKit
import UniformTypeIdentifiers

// Steps for a shortcut that already has a picture. None of them looks at the screen.

struct CoverPrivateDataIntent: AppIntent {
    static let title: LocalizedStringResource = "Cover Private Data"
    static let description = IntentDescription(
        "Covers what looks like an e-mail, a phone number, a key or a card, on this Mac. It can miss something, so look at the picture before you share it."
    )
    static var parameterSummary: some ParameterSummary { Summary("Cover private data in \(\.$picture)") }

    @Parameter(title: "Picture", supportedContentTypes: [.image]) var picture: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        try await .result(value: picture.changed { try await Self.covered($0, scale: $1) })
    }

    /// Nobody is there to pick from the suggestions, so all of them get covered.
    @concurrent static func covered(
        _ image: CGImage, scale: CGFloat, read: ReadText = { try await TextReader().read($0) },
        think: @Sendable (PictureText, _ known: [PrivateData]) async throws -> [PrivateData] = {
            try await PrivacyAssistant().find(in: $0, besides: $1).items
        },
        isSmart: Bool = PrivacyAssistant.state == .ready
    ) async throws -> CGImage {
        let text = try await read(image)
        var found = PrivateData.detect(in: text)
        if isSmart, !text.isEmpty { found += try await think(text, found) }
        let bounds = PixelRect(x: 0, y: 0, width: image.width, height: image.height)
        let document = ShotDocument(layers: found.flatMap(\.rects).map { Layer(content: .redaction($0.cover(in: bounds).cgRect)) })
        guard let result = ShotRenderer(scale: scale).burningRedactions(of: document, into: image) else { throw ImageFileError.encodingFailed }
        return result
    }
}

struct AddBackdropIntent: AppIntent {
    /// The names of the engine are not seen by the tool that writes down what an app can do.
    enum Gradient: String, AppEnum {
        case dawn, dusk, sea, forest, sand, rose, stone, night

        static let typeDisplayRepresentation: TypeDisplayRepresentation = "Gradient"
        static let caseDisplayRepresentations: [Gradient: DisplayRepresentation] = [
            .dawn: "Dawn", .dusk: "Dusk", .sea: "Sea", .forest: "Forest", .sand: "Sand", .rose: "Rose", .stone: "Stone", .night: "Night",
        ]
    }

    static let title: LocalizedStringResource = "Add Backdrop"
    static let description = IntentDescription("Puts a picture on a gradient, with round corners and a shadow.")
    static var parameterSummary: some ParameterSummary { Summary("Put \(\.$picture) on \(\.$gradient)") }

    @Parameter(title: "Picture", supportedContentTypes: [.image]) var picture: IntentFile
    @Parameter(title: "Gradient", default: .dusk) var gradient: Gradient

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let backdrop = Backdrop(fill: .gradient, gradient: Backdrop.Gradient(rawValue: gradient.rawValue) ?? .dusk)
        return try await .result(value: picture.changed { image, scale in
            guard let result = ShotRenderer(scale: scale).render(image, document: ShotDocument(backdrop: backdrop)) else { throw ImageFileError.encodingFailed }
            return result
        })
    }
}

extension IntentFile {
    /// Keeps the name and how large it is meant to be seen.
    @concurrent func changed(_ change: @Sendable (CGImage, CGFloat) async throws -> CGImage) async throws -> IntentFile {
        let data = try await data(contentType: .image)
        guard let image = ImageFile.decode(data) else { throw ImageFileError.unreadable(URL(filePath: filename)) }
        let scale = ImageFile.scale(of: data)
        let name = (filename as NSString).deletingPathExtension
        return try await IntentFile(data: ImageFile.png(change(image, scale), scale: scale), filename: name + ".png", type: .png)
    }
}
