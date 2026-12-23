import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Testing
@testable import PixelKit

struct PictureTextTests {
    private static func word(_ text: String, _ x: Int, _ y: Int, height: Int = 12) -> PictureText.Word {
        PictureText.Word(text, PixelRect(x: x, y: y, width: text.count * 8, height: height))
    }

    @Test func columnsAreReadOneAfterTheOther() {
        let text = PictureText(assembling: [
            Self.word("right", 300, 101), Self.word("left", 20, 100), Self.word("side", 58, 100),
            Self.word("goes", 20, 116), Self.word("on", 58, 117), Self.word("column", 300, 116),
        ])
        #expect(text.string == "left side\ngoes on\nright\ncolumn")
    }

    @Test func cellsOfARowStayTogether() {
        let text = PictureText(assembling: [
            Self.word("Name", 20, 10), Self.word("Size", 200, 12),
            Self.word("a.png", 20, 50), Self.word("4", 200, 49), Self.word("MB", 212, 49),
        ])
        #expect(text.string == "Name\tSize\na.png\t4 MB")
    }

    @Test func findsWordsWithoutTheirAccentsAndCase() {
        let text = PictureText(assembling: [Self.word("Migrar", 20, 10), Self.word("sessões,", 72, 10), Self.word("hoje", 140, 10)])
        #expect(text.matches("SESSOES") == [.init(text: "sessões", rect: PixelRect(x: 72, y: 10, width: 64, height: 12))])
        #expect(text.matches("migrar sess").map(\.rect) == [PixelRect(x: 20, y: 10, width: 116, height: 12)])
        #expect(text.matches("ontem").isEmpty)
    }

    /// Some characters take many bytes, so a place in the text is easily off by a few after them.
    @Test func findsTheRightWordAfterAccentsAndEmoji() {
        let text = PictureText(assembling: [
            Self.word("👩‍👩‍👧", 20, 10), Self.word("cafe\u{301}", 32, 10), Self.word("total", 72, 10), Self.word("R$", 120, 10),
        ])
        #expect(text.matches("total") == [.init(text: "total", rect: PixelRect(x: 72, y: 10, width: 40, height: 12))])
        #expect(text.matches("r$").map(\.rect.x) == [120])
    }

    @Test func wordsWithoutSpacesStayTogether() {
        let text = PictureText(assembling: [Self.word("設定", 20, 10), Self.word("を", 36, 10), Self.word("開く", 44, 10)])
        #expect(text.string == "設定を開く")
    }
}

struct TextReaderTests {
    /// Reading the whole screen at once shrinks it until text of this size is lost.
    @Test func readsSmallTextAnywhereOnALargeScreen() async throws {
        let canvas = Canvas(width: 2600, height: 1500)
        let places = [(30, 20), (1180, 700), (1230, 980), (2380, 1460), (640, 1030)]
        for (index, place) in places.enumerated() { canvas.write("Pedido 48\(index)7 aprovado", x: place.0, y: place.1, size: 12) }
        let text = try await TextReader().read(canvas.image)
        #expect(text.lines.count == places.count)
        for (index, place) in places.enumerated() {
            let match = try #require(text.matches("48\(index)7").first)
            #expect(abs(match.rect.middle.y - place.1 - 7) <= 4)
            #expect((place.0 + 30 ... place.0 + 80).contains(match.rect.middle.x))
        }
    }

    @Test func readsCodesNextToTheText() async throws {
        let canvas = Canvas(width: 900, height: 500)
        canvas.write("Pague com o app", x: 40, y: 40, size: 20)
        try canvas.draw(Self.code("https://example.com/pix?valor=48"), in: PixelRect(x: 500, y: 120, width: 240, height: 240))
        let text = try await TextReader().read(canvas.image)
        #expect(text.string == "Pague com o app\nhttps://example.com/pix?valor=48")
        let code = try #require(text.codes.first)
        #expect(text.paragraph(at: PixelPoint(x: 620, y: 240)) == code.rect)
        #expect(text.inside(code.rect).string == code.text)
        #expect(text.matches("PIX") == [code])
    }

    private static func code(_ text: String) throws -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        let picture = try #require(filter.outputImage)
        return try #require(CIContext().createCGImage(picture, from: picture.extent))
    }

    @Test func joinsAWordThatNoPieceHasWhole() async throws {
        let canvas = Canvas(width: 2500, height: 60)
        let token = "registro-de-pagamentos-recebidos-durante-o-mes-de-dezembro"
        canvas.write(token, x: 1040, y: 20, size: 16)
        #expect(try await TextReader().read(canvas.image).string == token)
    }

    @Test func piecesCoverThePictureAndOverlap() {
        for (width, height) in [(1, 1), (1300, 1024), (1301, 1025), (2544, 1394), (1400, 20_000)] {
            let pieces = TextReader.pieces(width: width, height: height)
            #expect(pieces.union == PixelRect(x: 0, y: 0, width: width, height: height))
            let rows = pieces.filter { $0.x == 0 }
            #expect(zip(rows, rows.dropFirst()).allSatisfy { $0.maxY - $1.y >= 100 })
        }
    }

    @Test func latinWordsDontComeInAnotherAlphabet() {
        #expect(TextReader.latin("АРІ", languages: [.init(identifier: "pt")]) == "API")
        #expect(TextReader.latin("Привет", languages: [.init(identifier: "pt")]) == "Привет")
        #expect(TextReader.latin("АРІ", languages: [.init(identifier: "uk")]) == "АРІ")
    }
}
