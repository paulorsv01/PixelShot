import Foundation
import Testing
@testable import PixelShot

struct TranslationTests {
    private static let texts: [String: String] = {
        let url = Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: "pt-BR")
        return url.flatMap { NSDictionary(contentsOf: $0) as? [String: String] } ?? [:]
    }()

    @Test func `The app speaks Brazilian Portuguese`() {
        #expect(Self.texts["History"] == "Histórico")
        let info = Bundle.main.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: "pt-BR")
        #expect(info != nil)
    }

    /// A translation with another number or kind of values shows garbage or crashes.
    @Test func `Translations take the same values as the text`() {
        for (text, translation) in Self.texts {
            #expect(Self.values(in: text) == Self.values(in: translation), "\(text)")
        }
    }

    private static func values(in text: String) -> [String] {
        text.matches(of: /%(?:\d+\$)?(@|lld|lf|d)/).map { String($0.1) }.sorted()
    }
}
