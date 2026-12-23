import CoreGraphics
import Observation
import PixelKit

/// What could be covered on a picture before it is shared. It only ever suggests: the person decides, and has to look at
/// the rest too.
@Observable
final class PrivacyReview {
    struct Suggestion: Identifiable, Equatable {
        let id: Int
        let item: PrivateData
        /// Whether covering everything includes it.
        var isChosen: Bool
    }

    enum Progress: Equatable {
        case notStarted, reading
        /// The rules are done and Apple Intelligence goes on looking.
        case thinking
        case done, failed
    }

    private(set) var suggestions: [Suggestion] = []
    private(set) var progress = Progress.notStarted
    /// Lines that Apple Intelligence refused to look at.
    private(set) var unreadLines = 0
    /// The one under the pointer in the list, to show where it is.
    var hoveredID: Int?
    private(set) var mode: Preferences.PrivacyMode

    @ObservationIgnored private let read: () async throws -> PictureText
    /// Looks for what is not known yet, and tells what it finds on the way.
    typealias Think = (
        _ text: PictureText, _ known: [PrivateData], _ found: @escaping @MainActor ([PrivateData]) -> Void
    ) async throws -> PrivacyAssistant.Result
    @ObservationIgnored private let think: Think
    @ObservationIgnored private let assistantState: () -> PrivacyAssistant.State
    @ObservationIgnored private var text: PictureText?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(
        mode: Preferences.PrivacyMode, read: @escaping () async throws -> PictureText,
        think: @escaping Think = { text, known, found in
            try await PrivacyAssistant().find(in: text, besides: known) { await found($0) }
        },
        assistantState: @escaping () -> PrivacyAssistant.State = { PrivacyAssistant.state }
    ) {
        self.mode = mode
        self.read = read
        self.think = think
        self.assistantState = assistantState
    }

    var assistant: PrivacyAssistant.State { assistantState() }

    /// Runs the first time somebody wants to cover something.
    func start() {
        guard progress == .notStarted else { return }
        run()
    }

    func select(_ mode: Preferences.PrivacyMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        run()
    }

    func toggle(_ id: Int) {
        guard let index = suggestions.firstIndex(where: { $0.id == id }) else { return }
        suggestions[index].isChosen.toggle()
    }

    /// For tests and for whoever closes the editor.
    func finished() async { await work?.value }
    func stop() { work?.cancel() }

    private func run() {
        work?.cancel()
        suggestions = []
        unreadLines = 0
        progress = .reading
        work = Task { [weak self] in await self?.look() }
    }

    private func look() async {
        do {
            let text = if let text { text } else { try await read() }
            guard !Task.isCancelled else { return }
            self.text = text
            let (known, people) = await Self.detect(in: text)
            guard !Task.isCancelled else { return }
            add(known, chosen: true)
            if mode == .smart, assistant == .ready, !text.isEmpty {
                progress = .thinking
                let result = try? await think(text, known) { [weak self] in
                    if !Task.isCancelled { self?.add($0, chosen: true) }
                }
                guard !Task.isCancelled else { return }
                add(result?.items ?? [], chosen: true)
                unreadLines = result?.unreadLines ?? text.lines.count
            }
            // Only a guess, so nothing is covered because of it alone.
            add(people, chosen: false)
            progress = .done
        } catch {
            if !Task.isCancelled { progress = .failed }
        }
    }

    @concurrent private static func detect(in text: PictureText) async -> (known: [PrivateData], people: [PrivateData]) {
        (PrivateData.detect(in: text), PrivateData.people(in: text))
    }

    private func add(_ items: [PrivateData], chosen: Bool) {
        for item in items where !suggestions.contains(where: { $0.item.covers(item) }) {
            suggestions.append(Suggestion(id: suggestions.count, item: item, isChosen: chosen))
        }
    }
}

extension PrivateData {
    /// Whether covering this one hides the other too.
    func covers(_ other: PrivateData) -> Bool {
        other.rects.allSatisfy { rect in rects.contains { $0.padded(by: 2).cgRect.contains(rect.cgRect) } }
    }
}
