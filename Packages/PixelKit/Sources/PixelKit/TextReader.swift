import CoreGraphics
import Vision

/// Reads what is written on a picture, and what its codes say, on this Mac.
///
/// Vision shrinks what it gets, which loses the small text of a whole screen. Reading it in pieces keeps every pixel.
public struct TextReader: Sendable {
    /// The largest piece that is still read at its full size, with room to spare.
    private static let piece = (width: 1300, height: 1024)
    /// Wide enough for most words to be whole in one piece or the other.
    private static let overlap = 160
    /// More at once are not faster, and each one takes memory. Nobody waits for what is read in the background.
    private static var piecesAtOnce: Int { Task.currentPriority <= .utility ? 1 : 4 }

    public init() {}

    public func read(_ image: CGImage) async throws -> PictureText {
        let pieces = Self.pieces(width: image.width, height: image.height)
        // Nobody should lose the text because of a code.
        async let codes = (try? Self.codes(on: image)) ?? []
        let words = try await withThrowingTaskGroup(of: [Fragment].self) { group in
            var waiting = pieces[...]
            func addNext() {
                guard let piece = waiting.popFirst(), let picture = image.cropping(to: piece.cgRect) else { return }
                group.addTask { try await Self.read(picture, at: piece, of: image) }
            }
            for _ in 0 ..< Self.piecesAtOnce { addNext() }
            var all: [Fragment] = []
            while let fragments = try await group.next() {
                all += fragments
                addNext()
            }
            return Self.merge(all)
        }
        return await PictureText(assembling: words, codes: codes)
    }

    /// Codes people scan. Vision also takes lines of text for some of the older kinds.
    private static let symbologies: [BarcodeSymbology] = [
        .qr, .microQR, .aztec, .dataMatrix, .pdf417, .code128, .ean13, .ean8, .upce,
    ]

    private static func codes(on image: CGImage) async throws -> [PictureText.Match] {
        var request = DetectBarcodesRequest()
        request.symbologies = symbologies
        let size = CGSize(width: image.width, height: image.height)
        return try await request.perform(on: image).compactMap { code in
            guard let text = code.payloadString?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return PictureText.Match(text: text, rect: PixelRect(code.boundingBox.toImageCoordinates(size, origin: .upperLeft).integral))
        }.sorted { ($0.rect.y, $0.rect.x) < ($1.rect.y, $1.rect.x) }
    }

    /// Lets macOS prepare its model, which takes more than a minute the first time and nobody should wait for.
    public static func prepare() async {
        guard let context = CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else { return }
        _ = try? await TextReader().read(image)
    }

    // MARK: - Pieces

    static func pieces(width: Int, height: Int) -> [PixelRect] {
        func cuts(_ length: Int, _ side: Int) -> [Int] {
            guard length > side else { return [0] }
            let count = (length - overlap + side - overlap - 1) / (side - overlap)
            return (0 ..< count).map { $0 * (length - side) / (count - 1) }
        }
        return cuts(height, piece.height).flatMap { y in
            cuts(width, piece.width).map { PixelRect(x: $0, y: y, width: min(width, piece.width), height: min(height, piece.height)) }
        }
    }

    /// A word as one piece shows it, which may be only a part of it.
    struct Fragment {
        var word: PictureText.Word
        var confidence: Float
        /// Where the piece ends in the middle of the word.
        var isCutBefore: Bool
        var isCutAfter: Bool
        /// Above or under, where there is nothing to put together again.
        var isCutAcross: Bool

        var isWhole: Bool { !isCutBefore && !isCutAfter && !isCutAcross }
    }

    private static func read(_ picture: CGImage, at piece: PixelRect, of image: CGImage) async throws -> [Fragment] {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = languages
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        // Codes, names and addresses are what people look for, and correcting them makes them wrong.
        request.textRecognitionOptions.useLanguageCorrection = false
        let size = CGSize(width: piece.width, height: piece.height)
        return try await request.perform(on: picture).flatMap { $0.document.text.words ?? [] }.compactMap { word in
            guard let best = word.topCandidates(1).first, !best.string.isEmpty else { return nil }
            let place = PixelRect(word.boundingBox.toImageCoordinates(size, origin: .upperLeft).integral)
            guard let rect = place.intersection(PixelRect(x: 0, y: 0, width: piece.width, height: piece.height)) else { return nil }
            let reach = 2
            return Fragment(
                word: PictureText.Word(latin(best.string), rect.offset(dx: piece.x, dy: piece.y)), confidence: best.confidence,
                isCutBefore: piece.x > 0 && rect.x <= reach,
                isCutAfter: piece.maxX < image.width && rect.maxX >= piece.width - reach,
                isCutAcross: (piece.y > 0 && rect.y <= reach) || (piece.maxY < image.height && rect.maxY >= piece.height - reach)
            )
        }
    }

    /// What the person reads, and English, which is on every screen.
    private static let languages: [Locale.Language] = {
        let supported = RecognizeDocumentsRequest().supportedRecognitionLanguages
        let preferred = Locale.preferredLanguages.map(Locale.Language.init(identifier:)) + [Locale.Language(identifier: "en")]
        return preferred.reduce(into: []) { languages, wanted in
            guard let match = supported.first(where: { $0.languageCode == wanted.languageCode && ($0.script == nil || $0.script == wanted.script) }),
                  !languages.contains(match) else { return }
            languages.append(match)
        }
    }()

    /// Short words such as API are sometimes read with Cyrillic letters that look the same. Nobody would find them.
    static func latin(_ word: String, languages: [Locale.Language] = languages) -> String {
        guard word.unicodeScalars.contains(where: { (0x0400 ... 0x04FF).contains($0.value) }),
              !languages.contains(where: { $0.script == "Cyrl" || cyrillic.contains($0.languageCode) }) else { return word }
        let letters = word.map { lookalikes[$0] ?? $0 }
        return letters.contains { $0.unicodeScalars.contains { (0x0400 ... 0x04FF).contains($0.value) } } ? word : String(letters)
    }

    private static let cyrillic: Set<Locale.LanguageCode?> = [.russian, .ukrainian]
    private static let lookalikes = Dictionary(uniqueKeysWithValues: zip("АВЕЅІЈКМНОРСТУХаеорсухіјѕ", "ABESIJKMHOPCTYXaeopcyxijs"))

    // MARK: - Putting the pieces together

    /// Words where two pieces overlap were read twice. The one that was read whole stays.
    static func merge(_ fragments: [Fragment]) -> [PictureText.Word] {
        var kept: [Fragment] = []
        for fragment in fragments.sorted(by: { ($0.isWhole ? 0 : 1, -$0.word.rect.width) < ($1.isWhole ? 0 : 1, -$1.word.rect.width) }) {
            guard let index = kept.firstIndex(where: { $0.word.rect.overlap(fragment.word.rect) > 0.5 || $0.continues(fragment) }) else {
                kept.append(fragment)
                continue
            }
            if let joined = kept[index].joined(with: fragment) {
                kept[index] = joined
            } else if kept[index].isWhole, fragment.isWhole, fragment.confidence > kept[index].confidence {
                kept[index] = fragment
            }
        }
        return kept.map(\.word)
    }
}

extension TextReader.Fragment {
    /// Both are parts of a word too long for the overlap.
    func continues(_ other: Self) -> Bool { ordered(with: other) != nil }

    private func ordered(with other: Self) -> (first: Self, second: Self)? {
        guard word.rect.isBeside(other.word.rect), word.rect.intersection(other.word.rect) != nil else { return nil }
        if isCutAfter, other.isCutBefore, word.rect.x < other.word.rect.x { return (self, other) }
        if isCutBefore, other.isCutAfter, other.word.rect.x < word.rect.x { return (other, self) }
        return nil
    }

    func joined(with other: Self) -> Self? {
        guard let (first, second) = ordered(with: other) else { return nil }
        // The letters at the cut are only halves, so they are left out of the comparison.
        let (start, end) = (first.word.text.dropLast(), second.word.text.dropFirst())
        let shared = (3 ... max(3, min(start.count, end.count))).reversed().first { count in
            count <= min(start.count, end.count) && start.suffix(count) == end.prefix(count)
        }
        guard let shared else { return nil }
        return Self(
            word: PictureText.Word(String(start) + String(end.dropFirst(shared)), first.word.rect.union(second.word.rect)),
            confidence: min(confidence, other.confidence),
            isCutBefore: first.isCutBefore, isCutAfter: second.isCutAfter, isCutAcross: first.isCutAcross || second.isCutAcross
        )
    }
}
