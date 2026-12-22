import FoundationModels
import Synchronization
import Testing
@testable import PixelKit

/// The model itself is different on every Mac and every version. What is tested is what happens around it.
struct PrivacyAssistantTests {
    private static let text = PictureText(assembling: ["Maria Souza", "Saldo R$ 3.200,00", "Maria Souza"].enumerated().flatMap { row, line in
        line.split(separator: " ").enumerated().map { column, word in
            PictureText.Word(String(word), PixelRect(x: column * 60, y: row * 40, width: 56, height: 12))
        }
    })

    @Test func answersPointAtTheirLine() async throws {
        let assistant = PrivacyAssistant { question in
            #expect(question == "1: Maria Souza\n2: Saldo R$ 3.200,00\n3: Maria Souza")
            return [.init(line: 3, words: "maria souza", kind: .person), .init(line: 2, words: "R$ 3.200,00", kind: .payment)]
        }
        #expect(try await assistant.find(in: Self.text).items == [
            PrivateData(kind: .person, text: "Maria Souza", rects: [PixelRect(x: 0, y: 80, width: 116, height: 12)]),
            PrivateData(kind: .payment, text: "R$ 3.200,00", rects: [PixelRect(x: 60, y: 40, width: 116, height: 12)]),
        ])
    }

    @Test func whatTheModelMakesUpIsLeftOut() async throws {
        let assistant = PrivacyAssistant { _ in
            [.init(line: 9, words: "3.200,00", kind: .payment), .init(line: 1, words: "João", kind: .person), .init(line: 1, words: "", kind: .message)]
        }
        #expect(try await assistant.find(in: Self.text).items.map(\.text) == ["3.200,00"])
    }

    /// The name of a field is what the model gets wrong most, and covering it hides nothing.
    @Test func theNameOfAFieldIsNotPrivate() async throws {
        let form = PictureText(assembling: [
            PictureText.Word("Senha", PixelRect(x: 0, y: 0, width: 40, height: 12)), PictureText.Word("abacaxi", PixelRect(x: 300, y: 0, width: 60, height: 12)),
            PictureText.Word("Telefone", PixelRect(x: 0, y: 60, width: 60, height: 12)), PictureText.Word("Ajustes", PixelRect(x: 0, y: 120, width: 60, height: 12)),
            PictureText.Word("Call after 6 pm", PixelRect(x: 0, y: 180, width: 120, height: 12)),
        ])
        let assistant = PrivacyAssistant { question in
            #expect(question == "1: Senha | abacaxi\n2: Telefone\n3: Ajustes\n4: Call after 6 pm")
            return [
                .init(line: 1, words: "Senha | abacaxi", kind: .password), .init(line: 2, words: "Telefone", kind: .phone),
                .init(line: 3, words: "Ajustes", kind: .person), .init(line: 4, words: "after 6 pm", kind: .person),
            ]
        }
        #expect(try await assistant.find(in: form).items.map(\.text) == ["abacaxi"])
    }

    /// One line that the model refuses must not leave the whole screen without an answer.
    @Test func aRefusalOnlyCostsTheLineThatCausedIt() async throws {
        let assistant = PrivacyAssistant { question in
            if question.contains("Saldo") { throw LanguageModelSession.GenerationError.guardrailViolation(.init(debugDescription: "")) }
            return [.init(line: 1, words: "Maria Souza", kind: .person)]
        }
        let result = try await assistant.find(in: Self.text)
        #expect(result.unreadLines == 1)
        #expect(result.items.count == 2)
    }

    @Test func aQuestionThatIsTooLongIsAskedInParts() async throws {
        let questions = Mutex<[String]>([])
        let assistant = PrivacyAssistant { question in
            guard !question.contains("\n") else { throw LanguageModelSession.GenerationError.exceededContextWindowSize(.init(debugDescription: "")) }
            questions.withLock { $0.append(question) }
            return []
        }
        #expect(try await assistant.find(in: Self.text).unreadLines == 0)
        #expect(questions.withLock { $0 } == ["1: Maria Souza", "1: Saldo R$ 3.200,00", "1: Maria Souza"])
    }

    /// Without a word about it, people would share what nobody looked at.
    @Test func saysHowMuchTheModelRefused() async throws {
        let assistant = PrivacyAssistant { _ in throw LanguageModelSession.GenerationError.guardrailViolation(.init(debugDescription: "")) }
        #expect(try await assistant.find(in: Self.text).unreadLines == 3)
    }

    @Test func longTextsAreSplitBetweenLines() async throws {
        let lengths = Mutex<[Int]>([])
        let assistant = PrivacyAssistant { question in
            lengths.withLock { $0.append(question.count) }
            return []
        }
        let words = (0 ..< 400).map { PictureText.Word("palavra-numero-\($0)", PixelRect(x: 0, y: $0 * 40, width: 100, height: 12)) }
        _ = try await assistant.find(in: PictureText(assembling: words))
        #expect(lengths.withLock { $0 }.count == 4)
        #expect(lengths.withLock { $0 }.allSatisfy { $0 < 3400 })
    }
}
