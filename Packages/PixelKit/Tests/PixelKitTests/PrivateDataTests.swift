import Foundation
import Testing
@testable import PixelKit

struct PrivateDataTests {
    /// Writes each string on a line of its own, and returns what gets found in them.
    private func found(_ lines: String...) -> [PrivateData] { PrivateData.detect(in: page(lines)) }

    private func page(_ lines: [String]) -> PictureText {
        PictureText(assembling: lines.enumerated().flatMap { row, line in
            var x = 0
            return line.split(separator: " ").map { word in
                defer { x += word.count * 8 + 4 }
                return PictureText.Word(String(word), PixelRect(x: x, y: row * 40, width: word.count * 8, height: 12))
            }
        })
    }

    // Built in pieces, so that nothing here looks like a real key to whoever scans the repository.
    private static let openKey = "sk-" + "proj-a8Kd03mXq7Lw92Zr5TnV"
    private static let gitKey = "ghp" + "_16C7e42F292c6912E7710c838347Ae178B4a"
    private typealias Kind = PrivateData.Kind
    private static let shapes: [(line: String, kind: Kind, text: String)] = [
        ("Write to ana.lima@example.com today", Kind.email, "ana.lima@example.com"),
        ("export KEY=\(openKey)", Kind.secret, openKey),
        (gitKey, Kind.secret, gitKey),
        ("password: hunter2", Kind.secret, "hunter2"),
        ("Senha = Abacaxi#9", Kind.secret, "Abacaxi#9"),
        ("a senha é gato42", Kind.secret, "gato42"),
        ("Authorization: Bearer abc.def", Kind.secret, "abc.def"),
        ("https://example.com/a?id=3&token=Zk29sldfj", Kind.secret, "&token=Zk29sldfj"),
        ("postgres://root:toor99@db.example.com/app", Kind.secret, "postgres://root:toor99@db.example.com/app"),
        ("4111 1111 1111 1111 exp 04/29", Kind.payment, "4111 1111 1111 1111"),
        ("GB82 WEST 1234 5698 7654 32", Kind.payment, "GB82 WEST 1234 5698 7654 32"),
        ("CPF 529.982.247-25", Kind.document, "529.982.247-25"),
        ("CNPJ 11.222.333/0001-81", Kind.document, "11.222.333/0001-81"),
        ("Ligue (31) 98765-4321", Kind.phone, "(31) 98765-4321"),
        ("Call +1 415 555 0132", Kind.phone, "+1 415 555 0132"),
        ("ssh root@ 203.0.113.42", Kind.network, "203.0.113.42"),
        ("Ship to 1 Infinite Loop, Cupertino, CA 95014", Kind.address, "1 Infinite Loop, Cupertino, CA 95014"),
    ]

    @Test(arguments: shapes)
    func findsWhatHasAShapeOfItsOwn(line: String, kind: PrivateData.Kind, text: String) throws {
        let item = try #require(found(line).first)
        #expect(item.kind == kind)
        #expect(item.text == text)
    }

    /// What is on every screen of a developer. A list full of it would hide what matters.
    @Test(arguments: [
        "commit 3a4dd4b0c5e1f2a798b6d4c3e2f1a0b9c8d7e6f5", "5C2F9A10-7B3D-4E6F-8A91-0B2C3D4E5F60", "2544 × 1394 px", "Version 27.0.0.1",
        "App/Recording/StreamRecordingController.swift:142", "2026-12-22 15:11:04", "Order 4111 1111 1111 1112", "111.111.111-11",
        "Reset your password", "Password: ••••••••", "http://192.168.0.12:8080/index.html", "The token is refreshed every hour",
        "applicationDidFinishLaunching(_:)", "@paulorsv01 commented", "58 tests in 14 suites passed",
    ])
    func leavesOrdinaryTextAlone(line: String) {
        #expect(found(line).isEmpty)
    }

    /// Two words alone in a line, as in the header of a page or a list of people, look like some other language.
    @Test func findsANameThatStandsAlone() {
        let names = ["Ana Souza", "Rachel Green", "John Smith", "Maria Oliveira"]
        #expect(PrivateData.people(in: page(names + ["Release Notes", "Save Changes", "System Settings"])).map(\.text) == names)
    }

    @Test func coversTheValueNextToItsLabel() {
        let text = PictureText(assembling: [
            .init("Password", PixelRect(x: 0, y: 0, width: 64, height: 12)), .init("kitten-42", PixelRect(x: 200, y: 1, width: 72, height: 12)),
            .init("Language", PixelRect(x: 0, y: 40, width: 64, height: 12)), .init("English", PixelRect(x: 200, y: 41, width: 56, height: 12)),
        ])
        #expect(PrivateData.detect(in: text) == [
            PrivateData(kind: .secret, text: "kitten-42", rects: [PixelRect(x: 200, y: 1, width: 72, height: 12)]),
        ])
    }

    /// The part of a link that opens it can't be covered letter by letter, because the places of letters are a guess.
    @Test func coversWholeWords() throws {
        let link = "https://example.com/a?id=3&token=Zk29sldfj"
        #expect(try #require(found(link).first).rects == [PixelRect(x: 0, y: 0, width: link.count * 8, height: 12)])
    }

    @Test func aCompanyNumberCanHaveLetters() {
        #expect(PrivatePattern.isCNPJ("12.ABC.345/01DE-35"))
        #expect(!PrivatePattern.isCNPJ("12.ABC.345/01DE-36"))
    }
}

struct PrivateDataRedactionTests {
    /// What a command prints has to be accepted by the other, and has to cover every line of what was found.
    @Test func whatIsFoundCanBeCovered() throws {
        let canvas = PixelRect(x: 0, y: 0, width: 200, height: 100)
        let found = [
            PrivateData(kind: .email, text: "a@b.co", rects: [PixelRect(x: 0, y: 10, width: 50, height: 10)]),
            PrivateData(kind: .address, text: "Rua A, 1", rects: [
                PixelRect(x: 20, y: 40, width: 60, height: 10), PixelRect(x: 20, y: 60, width: 30, height: 10),
            ]),
            PrivateData(kind: .email, text: "c@d.co", rects: [PixelRect(x: 90, y: 10, width: 50, height: 10)]),
        ]
        #expect(found.names == ["email-1", "address-1", "email-2"])
        let sent = try JSONEncoder().encode(found.redactions(in: canvas))
        var document = ShotDocument()
        try document.apply(JSONDecoder().decode([Annotation].self, from: sent), to: Canvas(width: 200, height: 100).image, renderer: ShotRenderer(scale: 1))
        #expect(document.redactions.count == 4)
        for rect in found.flatMap(\.rects) { #expect(document.redactions.contains { $0.contains(rect.cgRect) }) }
        #expect(document.annotations.count == 4)
    }
}
