import Foundation
import Observation

/// The first minutes with the app: the permission, the shortcuts and a first try. The app asks for nothing and takes
/// nothing before it is chosen here.
@Observable
final class Introduction {
    enum Step: Int, CaseIterable {
        case welcome, permission, shortcuts, practice, finish
    }

    enum Exercise: CaseIterable {
        case capture, measure, history

        var action: GlobalAction {
            switch self {
            case .capture: .openStage
            case .measure: .measure
            case .history: .history
            }
        }

        var needsScreen: Bool { self != .history }
    }

    /// What it needs from the rest of the app and from macOS.
    struct System {
        var canSeeScreen: () -> Bool
        /// Shows where the user allows it, and puts that away again.
        var askToSeeScreen: () -> Void
        var stopAsking: () -> Void = {}
        var isTaken: (Shortcut) -> Bool = { $0.isTakenBySystem }
        var use: ([GlobalAction: Shortcut]) -> Void
        var perform: (GlobalAction) -> Void
    }

    private(set) var step: Step { didSet { preferences.introductionStep = step.rawValue } }
    private(set) var canSeeScreen: Bool
    private(set) var hasAsked = false
    /// The chosen shortcuts that macOS still answers to.
    private(set) var taken: [GlobalAction] = []
    private(set) var completed: Set<Exercise> = []
    var checksForUpdates = true
    var hasUpdater: Bool { updater != nil }

    @ObservationIgnored var onFinish: (() -> Void)?
    private let preferences: Preferences
    private let updater: Updater?
    private let system: System

    init(preferences: Preferences, updater: Updater? = nil, system: System) {
        self.preferences = preferences
        self.updater = updater
        self.system = system
        step = preferences.introductionStep.flatMap(Step.init) ?? .welcome
        canSeeScreen = system.canSeeScreen()
        // Shown again from the settings, it starts with the choice made there.
        if let checks = updater?.checksAutomatically, preferences.introductionStep == nil { checksForUpdates = checks }
        refresh()
    }

    var shortcuts: [GlobalAction: Shortcut] { preferences.shortcuts }

    /// Nil while nothing was chosen, and for shortcuts that were set one by one.
    var choice: ShortcutSet? {
        if shortcuts.isEmpty { return hasChosenNone ? ShortcutSet.none : nil }
        return ShortcutSet.allCases.first { $0.shortcuts == shortcuts }
    }

    private var hasChosenNone = false

    var canContinue: Bool { step != .shortcuts || choice != nil || !shortcuts.isEmpty }

    func choose(_ set: ShortcutSet) {
        hasChosenNone = set == .none
        preferences.shortcuts = set.shortcuts
        system.use(set.shortcuts)
        refresh()
    }

    func askToSeeScreen() {
        hasAsked = true
        system.askToSeeScreen()
        refresh()
    }

    /// Looks again at what the user changes in System Settings, which tells nobody about it.
    func refresh() {
        let canSeeScreen = system.canSeeScreen()
        if canSeeScreen != self.canSeeScreen { self.canSeeScreen = canSeeScreen }
        let taken = GlobalAction.allCases.filter { shortcuts[$0].map(system.isTaken) ?? false }
        if taken != self.taken { self.taken = taken }
    }

    func canTry(_ exercise: Exercise) -> Bool { canSeeScreen || !exercise.needsScreen }

    func tryOut(_ exercise: Exercise) { system.perform(exercise.action) }

    func complete(_ exercise: Exercise) {
        guard step == .practice else { return }
        completed.insert(exercise)
    }

    func back() { move(by: -1) }

    func next() {
        guard canContinue else { return }
        step == .finish ? onFinish?() : move(by: 1)
    }

    /// The permission was given while its step is on the screen, or while macOS closed the app for it.
    var hasJustBeenAllowed: Bool { step == .permission && canSeeScreen }

    private func move(by offset: Int) {
        guard var next = Step(rawValue: step.rawValue + offset) else { return }
        if step == .permission { system.stopAsking() }
        refresh()
        if next == .permission, canSeeScreen { next = offset > 0 ? .shortcuts : .welcome }
        step = next
        refresh()
    }

    /// Closing the window early also ends it. It can be shown again from the settings.
    func end() {
        system.stopAsking()
        preferences.introductionStep = nil
        updater?.start()
        if step == .finish { updater?.checksAutomatically = checksForUpdates }
    }
}
