import Foundation
import NaturalLanguage

/// Something on a picture that people may not want to share, and what it takes to cover it.
public struct PrivateData: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Hashable, Sendable {
        /// Passwords, tokens and keys, which give access to something.
        case secret
        case email, phone, address
        /// Cards and bank accounts.
        case payment
        /// What a country gives a person or a company, such as a CPF or a social security number.
        case document
        /// The address of a computer.
        case network
        /// A QR code or a barcode, which can be a ticket, a payment or a way into an account.
        case code
        case person
        /// Anything else that only somebody who understands the text would notice.
        case other
    }

    public let kind: Kind
    public let text: String
    /// One for each line it takes.
    public let rects: [PixelRect]

    public init(kind: Kind, text: String, rects: [PixelRect]) {
        self.kind = kind
        self.text = text
        self.rects = rects
    }

    /// Finds what has a shape of its own, by rules that give the same answer every time.
    ///
    /// It says nothing about what it doesn't know, so an empty answer is no promise.
    public static func detect(in text: PictureText) -> [PrivateData] {
        let lines = text.lines.map { SpelledLine($0) }
        var found: [PrivateData] = []
        for (index, line) in lines.enumerated() {
            var taken: [Range<String.Index>] = []
            func add(_ kind: Kind, _ range: Range<String.Index>) {
                guard !taken.contains(where: { $0.overlaps(range) }), let rect = line.rect(of: range) else { return }
                taken.append(range)
                found.append(PrivateData(kind: kind, text: String(line.text[range]), rects: [rect]))
            }
            for (kind, range) in PrivatePattern.all(in: line.text) { add(kind, range) }
            // A form has the name of a field on one side and what was typed on the other.
            if PrivatePattern.namesSecret(line.text), let value = lines[(index + 1)...].first, value.line.isBesidePrevious,
               PrivatePattern.couldBeSecret(value.text), let rect = value.rect(of: value.text.startIndex ..< value.text.endIndex) {
                found.append(PrivateData(kind: .secret, text: value.text, rects: [rect]))
            }
        }
        return (found + text.codes.map { PrivateData(kind: .code, text: $0.text, rects: [$0.rect]) }).unique
    }

    /// Names of people, which are only a guess: a product can have one too.
    public static func people(in text: PictureText) -> [PrivateData] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        return text.lines.flatMap { line -> [PrivateData] in
            let line = SpelledLine(line)
            tagger.spell(line.text)
            var found: [PrivateData] = []
            tagger.enumerateTags(
                in: line.text.startIndex ..< line.text.endIndex, unit: .word, scheme: .nameType,
                options: [.omitWhitespace, .omitPunctuation, .joinNames]
            ) { tag, range in
                // A single word is a button or a product far more often than somebody.
                if tag == .personalName, line.text[range].contains(" "), let rect = line.rect(of: range) {
                    found.append(PrivateData(kind: .person, text: String(line.text[range]), rects: [rect]))
                }
                return true
            }
            return found
        }.unique
    }
}

public extension PixelRect {
    /// What to cover to hide something written here, with some room because the places of words are off by a pixel or two.
    func cover(in canvas: PixelRect) -> PixelRect {
        padded(by: max(2, Int((Double(height) * 0.2).rounded()))).intersection(canvas) ?? self
    }
}

public extension [PrivateData] {
    /// Tells them apart by what they are and not by what they say: "email-1", "email-2", "secret-1".
    var names: [String] {
        var counts: [PrivateData.Kind: Int] = [:]
        return map { item in
            counts[item.kind, default: 0] += 1
            return "\(item.kind.rawValue)-\(counts[item.kind] ?? 1)"
        }
    }

    /// The annotations that cover them.
    func redactions(in canvas: PixelRect) -> [Annotation] {
        zip(names, self).flatMap { name, item in
            item.rects.enumerated().map { index, rect in
                let layer = Layer(content: .redaction(rect.cover(in: canvas).cgRect))
                return Annotation(layer, names: [layer.id: index == 0 ? name : "\(name)-\(index + 1)"])
            }
        }
    }
}

extension PrivateData {
    /// Whether the words around it make it the name of somebody.
    static func namesPerson(_ range: Range<String.Index>, in text: String) -> Bool {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.spell(text)
        return tagger.tag(at: range.lowerBound, unit: .word, scheme: .nameType).0 == .personalName
    }
}

private extension NLTagger {
    /// Two words are too few to tell a language: "Ana Souza" passes for Croatian, where no names are known. English finds
    /// those as well as the names of other languages.
    func spell(_ text: String) {
        string = text
        guard let dominantLanguage, !Self.availableTagSchemes(for: .word, language: dominantLanguage).contains(.nameType) else { return }
        setLanguage(.english, range: text.startIndex ..< text.endIndex)
    }
}

/// A line with its text spelled out once, since every question about it needs that.
struct SpelledLine {
    let line: PictureText.Line
    let text: String
    private let ranges: [Range<String.Index>]

    init(_ line: PictureText.Line) {
        self.line = line
        (text, ranges) = line.spelled
    }

    /// Around whole words. Half a password is still a hint.
    func rect(of range: Range<String.Index>) -> PixelRect? { line.rect(of: range, in: ranges) }
}

public extension [PrivateData] {
    /// Two rules, or a rule and a model, can find the same thing.
    var unique: [PrivateData] {
        reduce(into: []) { kept, item in
            let isKnown = kept.contains { known in
                item.rects.allSatisfy { rect in known.rects.contains { $0.overlap(rect) > 0.8 && $0.width >= rect.width } }
            }
            if !isKnown { kept.append(item) }
        }
    }
}

/// The shapes that give private data away.
enum PrivatePattern {
    typealias Finding = (kind: PrivateData.Kind, range: Range<String.Index>)

    /// The most certain first, because what is found later can't claim the same words.
    static func all(in text: String) -> [Finding] {
        secrets(in: text) + emails(in: text) + payments(in: text) + documents(in: text) + networks(in: text) + detected(in: text)
    }

    // MARK: - Secrets

    static func namesSecret(_ text: String) -> Bool { text.wholeMatch(of: secretName) != nil }

    /// A value and not the next label, a sentence or the dots that already hide it.
    static func couldBeSecret(_ text: String) -> Bool {
        let letters = text.filter { $0.isLetter || $0.isNumber }
        return letters.count >= 4 && text.split(separator: " ").count <= 2
    }

    nonisolated(unsafe) private static let secretName =
        /(?i)\W*(?:[\w .\-]{0,24}(?:password|passwd|senha|secret|segredo|token|api[ _\-]?key|chave(?: de)? (?:api|acesso|secreta)|access[ _\-]?key|private[ _\-]?key|recovery code|verification code|c[óo]digo de (?:verifica[çc][ãa]o|recupera[çc][ãa]o|acesso)))\s*[:=]?\s*/
    nonisolated(unsafe) private static let namedSecret =
        /(?i)(?:password|passwd|pwd|senha|secret|segredo|token|api[ _\-]?key|chave(?: de)? (?:api|acesso|secreta)|access[ _\-]?key|private[ _\-]?key|authorization|bearer|c[óo]digo de (?:verifica[çc][ãa]o|recupera[çc][ãa]o|acesso)|verification code|recovery code)["']?(?:\s*[:=]\s*|(?<said>\s+(?:is|é)\s+))["']?(?:bearer\s+|basic\s+)?(?<value>[^\s"',;]{4,})/
    /// Prefixes that companies put on their keys so that they can be recognized.
    nonisolated(unsafe) private static let knownKey =
        /(?:sk-(?:ant-|proj-)?[A-Za-z0-9_\-]{16,}|[rsp]k_(?:live|test)_[A-Za-z0-9]{10,}|whsec_[A-Za-z0-9]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_\-]{16,}|xox[abeoprs]-[A-Za-z0-9\-]{10,}|(?:AKIA|ASIA)[0-9A-Z]{14,}|AIza[0-9A-Za-z_\-]{30,}|ya29\.[0-9A-Za-z_\-]{20,}|npm_[A-Za-z0-9]{30,}|hf_[A-Za-z0-9]{24,}|SG\.[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{16,}|eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-.]{8,}|-----BEGIN [A-Z ]*PRIVATE KEY-----)/
    /// The part of an address on the web that lets anyone who has it in.
    nonisolated(unsafe) private static let secretInLink =
        /(?i)[?&#](?:access_token|id_token|refresh_token|token|key|api_?key|sk|sig|signature|code|auth|password|pwd|secret|session|invite)=[^\s&#]{6,}/
    nonisolated(unsafe) private static let loginInLink = /(?i)[a-z][a-z0-9+.\-]*:\/\/[^\s:\/@]+:[^\s\/@]+@[^\s]+/
    nonisolated(unsafe) private static let longWord = /[A-Za-z0-9_\-+\/=.~]{20,}/

    private static func secrets(in text: String) -> [Finding] {
        text.matches(of: knownKey).map { (.secret, $0.range) }
            + text.matches(of: loginInLink).map { (.secret, $0.range) }
            + text.matches(of: secretInLink).map { (.secret, $0.range) }
            // In a sentence, the next word is only a password when it looks like one.
            + text.matches(of: namedSecret).filter { match in
                couldBeSecret(String(match.output.value)) && (match.output.said == nil || match.output.value.contains(where: \.isNumber))
            }
                .map { (.secret, $0.output.value.startIndex ..< $0.output.value.endIndex) }
            + text.matches(of: longWord).filter { isRandom($0.output) }.map { (.secret, $0.range) }
    }

    /// Letters and digits in an order that no name, file or address has.
    static func isRandom(_ word: Substring) -> Bool {
        // Those of commits and of records, which are on every screen of a developer and open nothing.
        if word.wholeMatch(of: /[0-9a-f]{40}|[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/) != nil { return false }
        let parts = word.split { !$0.isLetter && !$0.isNumber }
        guard let longest = parts.max(by: { $0.count < $1.count }), longest.count >= 16 else { return false }
        // From a letter to a digit and back, or from small to capital letters where no word begins.
        let changes = zip(longest, longest.dropFirst()).filter { before, after in
            before.isNumber != after.isNumber || (before.isUppercase && after.isLowercase) || (before.isLowercase && after.isUppercase)
        }.count
        guard longest.contains(where: \.isNumber), longest.contains(where: \.isLetter) else { return false }
        return changes * 4 >= longest.count
    }

    // MARK: - People and places

    nonisolated(unsafe) private static let email = /[A-Za-z0-9._%+\-]+\s?@\s?[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}/

    private static func emails(in text: String) -> [Finding] { text.matches(of: email).map { (.email, $0.range) } }

    private static let detector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue | NSTextCheckingResult.CheckingType.address.rawValue
    )
    nonisolated(unsafe) private static let brazilianPhone = /(?:\+?55\s?)?\(?\b[1-9]{2}\)?\s?9?\s?\d{4}[\s\-]\d{4}\b/

    private static func detected(in text: String) -> [Finding] {
        let phones = text.matches(of: brazilianPhone).map { Finding(.phone, $0.range) }
        let others = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match -> Finding? in
            guard let range = Range(match.range, in: text) else { return nil }
            if match.resultType == .address {
                // The name of a city alone is not where somebody lives.
                let parts = match.addressComponents
                return parts?[.street] != nil && parts?[.city] != nil || parts?[.zip] != nil && parts?[.street] != nil ? (.address, range) : nil
            }
            // Sizes, dates and identifiers have as many digits, but are not written as a phone is.
            let digits = text[range].filter(\.isNumber).count
            let isWritten = text[range].contains { "+()".contains($0) } || text[range].filter { " -.".contains($0) }.count >= 2
            return (8 ... 15).contains(digits) && isWritten ? (.phone, range) : nil
        } ?? []
        return phones + others
    }

    nonisolated(unsafe) private static let ip = /\b(?:\d{1,3}\.){3}\d{1,3}\b/

    private static func networks(in text: String) -> [Finding] {
        text.matches(of: ip).filter { match in
            let numbers = match.output.split(separator: ".").compactMap { Int($0) }
            // Everyone has these at home.
            let isLocal = [0, 10, 127].contains(numbers[0]) || numbers[0] == 192 && numbers[1] == 168
                || numbers[0] == 172 && (16 ... 31).contains(numbers[1])
            let isVersion = text[..<match.range.lowerBound].contains(/(?i)\bv(?:er(?:sion|são)?)?\.?\s?$/)
            return numbers.allSatisfy { $0 <= 255 } && !isLocal && !isVersion
        }.map { (.network, $0.range) }
    }

    // MARK: - Numbers that check themselves

    nonisolated(unsafe) private static let card = /\b\d(?:[ \-]?\d){12,18}\b/
    nonisolated(unsafe) private static let iban = /\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,7}(?: ?[A-Z0-9]{1,3})?\b/
    nonisolated(unsafe) private static let cpf = /\b\d{3}\.?\d{3}\.?\d{3}-?\d{2}\b/
    nonisolated(unsafe) private static let cnpj = /\b[0-9A-Z]{2}\.?[0-9A-Z]{3}\.?[0-9A-Z]{3}\/?[0-9A-Z]{4}-?\d{2}\b/
    nonisolated(unsafe) private static let socialSecurity = /\b(?!000|666|9)\d{3}-(?!00)\d{2}-(?!0000)\d{4}\b/

    private static func payments(in text: String) -> [Finding] {
        text.matches(of: card).filter { isCard($0.output) }.map { (.payment, $0.range) }
            + text.matches(of: iban).filter { isIBAN($0.output) }.map { (.payment, $0.range) }
    }

    private static func documents(in text: String) -> [Finding] {
        text.matches(of: cpf).filter { isCPF($0.output) }.map { (.document, $0.range) }
            + text.matches(of: cnpj).filter { isCNPJ($0.output) }.map { (.document, $0.range) }
            + text.matches(of: socialSecurity).map { (.document, $0.range) }
    }

    static func isCard(_ text: Substring) -> Bool {
        let digits = text.compactMap(\.wholeNumberValue)
        guard (13 ... 19).contains(digits.count), let first = digits.first, (2 ... 6).contains(first) else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { sum, item in
            let doubled = item.element * (item.offset % 2 == 0 ? 1 : 2)
            return sum + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum % 10 == 0
    }

    static func isIBAN(_ text: Substring) -> Bool {
        let letters = text.filter { $0 != " " }
        guard (15 ... 34).contains(letters.count) else { return false }
        let moved = letters.dropFirst(4) + letters.prefix(4)
        let rest = moved.reduce(0) { rest, letter in
            guard let value = Int(String(letter), radix: 36) else { return rest }
            return (rest * (value > 9 ? 100 : 10) + value) % 97
        }
        return rest == 1
    }

    static func isCPF(_ text: Substring) -> Bool {
        let digits = text.compactMap(\.wholeNumberValue)
        guard digits.count == 11, Set(digits).count > 1 else { return false }
        return [9, 10].allSatisfy { count in
            let sum = digits.prefix(count).enumerated().reduce(0) { $0 + $1.element * (count + 1 - $1.offset) }
            return sum * 10 % 11 % 10 == digits[count]
        }
    }

    /// Since 2026 the first twelve can be letters too, which count by their place in ASCII.
    static func isCNPJ(_ text: Substring) -> Bool {
        let values = text.filter { $0.isLetter || $0.isNumber }.compactMap { $0.asciiValue.map { Int($0) - 48 } }
        guard values.count == 14, Set(values).count > 1 else { return false }
        return [12, 13].allSatisfy { count in
            let sum = values.prefix(count).reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset % 8 + 2) }
            let rest = sum % 11
            return (rest < 2 ? 0 : 11 - rest) == values[count]
        }
    }
}
