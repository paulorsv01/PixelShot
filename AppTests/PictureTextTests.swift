import AppKit
import PixelKit
import Testing
@testable import PixelShot

private nonisolated func line(_ words: String..., x: Int = 20, y: Int) -> [PictureText.Word] {
    var x = x
    return words.map { word in
        defer { x += word.count * 8 + 8 }
        return PictureText.Word(word, PixelRect(x: x, y: y, width: word.count * 8, height: 14))
    }
}

private nonisolated let page = PictureText(assembling: line("Write", "to", "ana@example.com", y: 40) + line("Meet", y: 140) + line("Ana", "Souza", y: 200))
private nonisolated let email = page.matches("ana@example.com")[0].rect

/// Lets a test decide when the reading ends.
private actor Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var arrival: CheckedContinuation<Void, Never>?
    private var isWaitedFor = false

    func wait() async {
        isWaitedFor = true
        arrival?.resume()
        arrival = nil
        await withCheckedContinuation { waiting.append($0) }
    }

    func arrived() async {
        if !isWaitedFor { await withCheckedContinuation { arrival = $0 } }
    }

    func open() {
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

@MainActor
struct StageTextTests {
    private final class Result {
        var outcomes: [StageModel.Outcome] = []
        var area: PixelRect? { if case let .text(_, rect) = outcomes.last { rect } else { nil } }
    }

    private let result = Result()

    private func stage(request: StageModel.Request? = nil) async -> StageModel {
        let model = StageModel(displays: [Screens.display()], mode: .area, request: request, read: { _ in page })
        model.onOutcome = { [result] in result.outcomes.append($0) }
        await model.prepare()
        model.select(.text)
        while model.texts.isEmpty { await Task.yield() }
        return model
    }

    @Test(.timeLimit(.minutes(1))) func aClickTakesTheParagraphUnderThePointer() async throws {
        let model = await stage()
        model.pointerMoved(to: CGPoint(x: 60, y: 46), on: 1)
        let paragraph = try #require(model.hoveredText)
        model.pointerDown(at: CGPoint(x: 60, y: 46), on: 1, modifiers: [])
        model.pointerUp(modifiers: [])
        #expect(result.area == paragraph)
        #expect(page.inside(paragraph).string == "Write to ana@example.com")
    }

    @Test(.timeLimit(.minutes(1))) func aDragTakesWhatIsInsideAndReturnEverything() async {
        let model = await stage()
        model.pointerDown(at: CGPoint(x: 10, y: 190), on: 1, modifiers: [])
        model.pointerDragged(to: CGPoint(x: 300, y: 230), modifiers: [])
        model.pointerUp(modifiers: [])
        #expect(result.area == PixelRect(x: 10, y: 190, width: 290, height: 40))
        model.confirm()
        #expect(result.area == Screens.display().bounds)
    }

    /// A click on an empty place would copy nothing and close the frozen screen.
    @Test(.timeLimit(.minutes(1))) func aClickOnNothingStays() async {
        let model = await stage()
        model.pointerDown(at: CGPoint(x: 350, y: 120), on: 1, modifiers: [])
        model.pointerUp(modifiers: [])
        #expect(result.outcomes.isEmpty)
    }
}

@MainActor
struct LibraryTextTests {
    private let store = ShotStore(root: FileManager.default.temporaryDirectory.appending(path: "PixelShotTests-\(UUID())"))

    private func record(_ document: ShotDocument = ShotDocument()) -> ShotRecord {
        ShotRecord(createdAt: .now, kind: .area, pixelWidth: 400, pixelHeight: 300, scale: 1, document: document)
    }

    @Test(.timeLimit(.minutes(1))) func capturesAreFoundByWhatIsWrittenOnThem() async throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        let library = ShotLibrary(store: store) { _ in page }
        let shot = record()
        try await library.add(shot, image: Screens.display().image)
        #expect(!library.matches(shot, "souza"))
        await library.readTexts()
        #expect(library.matches(shot, "souza"))
        #expect(!library.matches(shot, "invoice"))

        // The next time the app opens there is nothing to read again.
        let reopened = ShotLibrary(store: store) { _ in throw CancellationError() }
        await reopened.load()
        await reopened.readTexts()
        #expect(reopened.matches(shot, "souza"))

        reopened.removeTexts()
        #expect(!reopened.matches(shot, "souza"))
        #expect(!store.hasText(of: shot.id))
    }

    /// Reading takes seconds. Somebody who covers a word in the meantime must not find it by searching.
    @Test(.timeLimit(.minutes(1))) func whatIsCoveredWhileItIsReadIsForgotten() async throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        let gate = Gate()
        let covered = PictureText(assembling: line("Ana", "Souza", y: 200))
        let answers = Answers([page, covered])
        let library = ShotLibrary(store: store) { _ in
            let answer = await answers.next()
            if answer == page { await gate.wait() }
            return answer
        }
        var shot = record()
        try await library.add(shot, image: Screens.display().image)
        let reading = Task { await library.readTexts() }
        await gate.arrived()
        shot.document.layers = [Layer(content: .redaction(email.cgRect))]
        try await library.saveEdits(shot, wallpaper: nil)
        await gate.open()
        await reading.value
        #expect(!library.matches(shot, "ana@example.com"))
        #expect(library.matches(shot, "souza"))
        #expect(store.text(of: shot.id) == covered)
    }

    private actor Answers {
        private var texts: [PictureText]
        init(_ texts: [PictureText]) { self.texts = texts }
        func next() -> PictureText { texts.count > 1 ? texts.removeFirst() : texts[0] }
    }
}

@MainActor
struct PrivacyReviewTests {
    private func editor(_ review: PrivacyReview) -> EditorModel {
        EditorModel(image: Screens.display().image, document: ShotDocument(), renderer: ShotRenderer(scale: 1), privacy: review)
    }

    private func texts(_ suggestions: [PrivacyReview.Suggestion]) -> [String] { suggestions.map(\.item.text) }

    @Test func nothingIsReadBeforeSomebodyWantsToCover() async {
        let review = PrivacyReview(mode: .basic) { page }
        let model = editor(review)
        model.tool = .arrow
        #expect(review.progress == .notStarted)
        model.tool = .redaction
        await review.finished()
        #expect(review.progress == .done)
        #expect(texts(model.suggestions).contains("ana@example.com"))
    }

    /// A name is only a guess. Covering everything because of it would hide what people want to show.
    @Test func guessesAreNotCoveredWithTheRest() async throws {
        let review = PrivacyReview(mode: .basic) { page }
        review.start()
        await review.finished()
        let guess = try #require(review.suggestions.first { $0.item.kind == .person })
        #expect(!guess.isChosen)
        #expect(review.suggestions.filter(\.isChosen).map(\.item.text) == ["ana@example.com"])
        review.toggle(guess.id)
        #expect(review.suggestions.filter(\.isChosen).count == 2)
    }

    @Test func coveringIsOneStepAndUndoingOffersItAgain() async {
        let review = PrivacyReview(mode: .basic) { page }
        let model = editor(review)
        model.tool = .redaction
        await review.finished()
        let all = model.suggestions
        model.cover(all)
        #expect(model.suggestions.isEmpty)
        #expect(model.document.redactions.contains { $0.contains(email.cgRect) })
        model.undo()
        #expect(model.document.layers.isEmpty)
        #expect(model.suggestions == all)
    }

    @Test func aClickOnASuggestionCoversOnlyThatOne() async {
        let review = PrivacyReview(mode: .basic) { page }
        let model = editor(review)
        model.tool = .redaction
        await review.finished()
        let count = model.suggestions.count
        model.begin(at: CGPoint(x: email.cgRect.midX, y: email.cgRect.midY))
        model.end()
        #expect(model.document.redactions.count == 1)
        #expect(model.suggestions.count == count - 1)
        model.undo()
        #expect(model.document.layers.isEmpty)
        #expect(!model.canUndo)
    }

    @Test func aSolidLookOnlyBelongsToRedactions() async throws {
        let model = editor(PrivacyReview(mode: .basic) { page })
        model.setRedactionLook(.solid)
        for tool in [EditorModel.Tool.redaction, .rectangle] {
            model.tool = tool
            model.begin(at: CGPoint(x: 10, y: 10))
            model.drag(to: CGPoint(x: 80, y: 60))
            model.end()
        }
        #expect(model.document.layers.map(\.style.isFilled) == [true, false])
    }

    @Test func theSmartModeAddsToTheRules() async throws {
        let amount = PrivateData(kind: .other, text: "Meet", rects: page.matches("Meet").map(\.rect))
        let known = PrivateData(kind: .email, text: "ana@example.com", rects: [email])
        let review = PrivacyReview(
            mode: .smart, read: { page }, think: { _, _, _ in .init(items: [known, amount], unreadLines: 3) }, assistantState: { .ready }
        )
        review.start()
        await review.finished()
        #expect(review.suggestions.filter { $0.item.text == "ana@example.com" }.count == 1)
        #expect(review.suggestions.contains { $0.item.text == "Meet" && $0.isChosen })
        #expect(review.unreadLines == 3)

        review.select(.basic)
        await review.finished()
        #expect(!review.suggestions.contains { $0.item.text == "Meet" })
        #expect(review.unreadLines == 0)
    }

    /// The model takes seconds for a full screen, and the first piece is there long before the last.
    @Test func whatTheModelFindsShowsUpRightAway() async {
        let meet = PrivateData(kind: .other, text: "Meet", rects: page.matches("Meet").map(\.rect))
        let (rest, finish) = AsyncStream.makeStream(of: Void.self)
        let review = PrivacyReview(mode: .smart, read: { page }, think: { _, known, found in
            #expect(known.contains { $0.text == "ana@example.com" })
            found([meet])
            for await _ in rest {}
            return .init(items: [meet], unreadLines: 0)
        }, assistantState: { .ready })
        review.start()
        while !review.suggestions.contains(where: { $0.item == meet }) { await Task.yield() }
        #expect(review.progress == .thinking)
        finish.finish()
        await review.finished()
        #expect(review.suggestions.filter { $0.item == meet }.count == 1)
    }

    /// Without Apple Intelligence, or when it fails, what the rules found must still be there.
    @Test(arguments: [PrivacyAssistant.State.turnedOff, .preparing, .unsupported, .ready])
    func theRulesNeedNothingElse(state: PrivacyAssistant.State) async {
        let review = PrivacyReview(
            mode: .smart, read: { page }, think: { _, _, _ in throw CancellationError() }, assistantState: { state }
        )
        review.start()
        await review.finished()
        #expect(review.suggestions.contains { $0.item.text == "ana@example.com" })
        #expect(review.progress == .done)
    }
}

@MainActor
struct AgentHandoffTests {
    private func record(_ document: ShotDocument = ShotDocument()) -> ShotRecord {
        ShotRecord(createdAt: .now, kind: .area, pixelWidth: 400, pixelHeight: 300, scale: 1, document: document)
    }

    /// The commands are pasted into a shell, where the space in the name of a debug build would cut the path.
    @Test func commandsWorkWhenPasted() {
        let shot = record()
        let message = AgentHandoff.message(for: shot, tool: "/Applications/PixelShot Debug.app/Contents/Helpers/pixelshot")
        #expect(message.contains("'/Applications/PixelShot Debug.app/Contents/Helpers/pixelshot' history export --id \(shot.id.uuidString)"))
        #expect(!message.contains("history annotations"))
    }

    @Test func whatWasDrawnIsMentionedOnlyWhenThereIsSome() {
        let shot = record(ShotDocument(layers: [Layer(content: .counter(center: CGPoint(x: 9, y: 9), number: 1))]))
        #expect(AgentHandoff.message(for: shot, tool: "/bin/pixelshot").contains("/bin/pixelshot history annotations --id \(shot.id.uuidString)"))
    }
}
