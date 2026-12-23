import AppIntents

// What Spotlight, Siri and the Shortcuts app can start. The screen freezes, and a person decides what happens next. Capturing the
// whole screen at once is left out: a script can run a shortcut, and it would get a picture that nobody chose.

struct CaptureIntent: AppIntent {
    enum Subject: String, AppEnum {
        case area, window, page, text

        static let typeDisplayRepresentation: TypeDisplayRepresentation = "Subject"
        static let caseDisplayRepresentations: [Subject: DisplayRepresentation] = [
            .area: "Area", .window: "Window", .page: "Page That Scrolls", .text: "Text",
        ]
    }

    static let title: LocalizedStringResource = "Capture"
    static let description = IntentDescription("Freezes the screen, for you to choose what to capture on it.")
    static var parameterSummary: some ParameterSummary { Summary("Capture \(\.$subject)") }

    @Parameter(title: "Subject", default: .area) var subject: Subject
    @Dependency private var model: AppModel

    init() {}
    init(_ subject: Subject) { self.subject = subject }

    @MainActor func perform() async throws -> some IntentResult {
        switch subject {
        case .area: model.perform(.openStage)
        case .window: model.capture(.window)
        case .page: model.capture(.scroll)
        case .text: model.capture(.text)
        }
        return .result()
    }
}

struct RecordIntent: AppIntent {
    static let title: LocalizedStringResource = "Record"
    static let description = IntentDescription("Freezes the screen, for you to choose what to record. Run it again to stop.")

    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult {
        model.perform(.record)
        return .result()
    }
}

struct MeasureIntent: AppIntent {
    static let title: LocalizedStringResource = "Measure"
    static let description = IntentDescription("Freezes the screen, for you to measure what is on it.")

    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult {
        model.perform(.measure)
        return .result()
    }
}

struct HistoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Show History"
    static let description = IntentDescription("Shows what you captured before.")

    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult {
        model.showHistory()
        return .result()
    }
}

struct PixelShotShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureIntent(.area), phrases: ["Capture with \(.applicationName)", "Take a screenshot with \(.applicationName)"],
            shortTitle: "Capture", systemImageName: "viewfinder"
        )
        AppShortcut(intent: RecordIntent(), phrases: ["Record with \(.applicationName)"], shortTitle: "Record", systemImageName: "record.circle")
        AppShortcut(intent: MeasureIntent(), phrases: ["Measure with \(.applicationName)"], shortTitle: "Measure", systemImageName: "ruler")
        AppShortcut(
            intent: CaptureIntent(.text), phrases: ["Copy text with \(.applicationName)"], shortTitle: "Copy Text", systemImageName: "text.viewfinder"
        )
        AppShortcut(
            intent: CaptureIntent(.page), phrases: ["Capture a page with \(.applicationName)"], shortTitle: "Scrolling Capture",
            systemImageName: "arrow.up.and.down.text.horizontal"
        )
        AppShortcut(intent: HistoryIntent(), phrases: ["Show the \(.applicationName) history"], shortTitle: "Show History", systemImageName: "clock")
    }
}
