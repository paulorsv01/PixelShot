import SwiftUI

/// Dark in every appearance, like the icon and the frozen screen: the scene at the top shows what the text says, and
/// the lines are the only thing in the accent besides what to do next.
struct IntroductionView: View {
    static let size = CGSize(width: 680, height: 640)

    let introduction: Introduction
    var route = ScreenAccessRoute()

    private var appName: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "PixelShot" }

    var body: some View {
        VStack(spacing: 0) {
            ZStack { scene.id(introduction.step).transition(.blurReplace) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(-1)
            VStack(spacing: Space.l) {
                VStack(spacing: Space.s) {
                    Text(title).font(.system(size: 30, weight: .bold))
                    Text(message).font(.title3).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                details
            }
            .id(introduction.step)
            .transition(.blurReplace)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 500)
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background { Backdrop() }
        .overlay(alignment: .topTrailing) {
            Button("Skip") { introduction.onFinish?() }
                .buttonStyle(.plain)
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(Space.l)
                .contentShape(.rect)
                .help("You can come back to this from the settings")
                .isPresent(introduction.step != .finish)
        }
        .animation(.smooth(duration: 0.4), value: introduction.step)
        .task(id: introduction.hasJustBeenAllowed) {
            // Long enough to see that it worked.
            guard introduction.hasJustBeenAllowed, (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }
            if introduction.hasJustBeenAllowed { introduction.next() }
        }
        .task {
            // System Settings doesn't tell when something changes there.
            while !Task.isCancelled {
                introduction.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder private var scene: some View {
        switch introduction.step {
        case .welcome: TourScene()
        case .permission: PermissionScene(route: route, appName: appName, isAllowed: introduction.canSeeScreen)
        case .shortcuts: KeysScene(choice: introduction.choice ?? .macOS)
        case .practice: PracticeScene()
        case .finish: MenuScene(shortcuts: introduction.shortcuts)
        }
    }

    private var title: LocalizedStringKey {
        switch introduction.step {
        case .welcome: "Freeze it. Then take what you need."
        case .permission: introduction.canSeeScreen ? "PixelShot can see the screen" : "Let PixelShot see the screen"
        case .shortcuts: "Choose your shortcuts"
        case .practice: "Your turn"
        case .finish: "Always up here"
        }
    }

    private var message: LocalizedStringKey {
        switch introduction.step {
        case .welcome: "Capture, measure and record anything on the screen. Nothing leaves this Mac."
        case .permission where introduction.canSeeScreen: "That was the only thing it needs from macOS."
        case .permission where !introduction.hasAsked: "macOS keeps a list of the apps that can. Add it there."
        case .permission: route == .drop
            ? "Drag it into the list in System Settings, then reopen it."
            : "Click + under the upper list and choose it, then reopen it."
        case .shortcuts: "None is taken before you choose."
        case .practice: "Try it on the two cards above."
        case .finish: "Every capture is copied right away and kept in the history."
        }
    }

    @ViewBuilder private var details: some View {
        switch introduction.step {
        case .welcome: EmptyView()
        case .permission:
            Button("Show Me Again") { introduction.askToSeeScreen() }
                .buttonStyle(.glass)
                .controlSize(.large)
                .isPresent(introduction.hasAsked && !introduction.canSeeScreen)
        case .shortcuts: ShortcutChoices(introduction: introduction)
        case .practice: Exercises(introduction: introduction)
        case .finish: FinishingTouches(introduction: introduction)
        }
    }

    // The same buttons stay in place through every step. SwiftUI can hang when focusable controls come and go.
    private var footer: some View {
        ZStack {
            StepDots(step: introduction.step)
            HStack(spacing: Space.s) {
                Button("Back", systemImage: "chevron.left") { introduction.back() }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .buttonStyle(.glass)
                    .isPresent(introduction.step != .welcome)
                Spacer()
                Button("Not Now") { introduction.next() }
                    .buttonStyle(.glass)
                    .isPresent(isMissingPermission)
                Button(action: proceed) { Text(proceedTitle).fontWeight(.semibold).frame(minWidth: 72) }
                    .buttonStyle(MainActionStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!introduction.canContinue)
            }
        }
        .controlSize(.extraLarge)
        .padding(Space.xl)
    }

    private var isMissingPermission: Bool { introduction.step == .permission && !introduction.canSeeScreen }

    private func proceed() {
        guard isMissingPermission else { return introduction.next() }
        introduction.hasAsked ? AppRelaunch.perform() : introduction.askToSeeScreen()
    }

    private var proceedTitle: LocalizedStringKey {
        switch introduction.step {
        case .welcome: "Get Started"
        case .permission where isMissingPermission: introduction.hasAsked ? "Reopen" : "Allow…"
        case .permission, .shortcuts, .practice: "Continue"
        case .finish: "Start Using It"
        }
    }
}

private extension View {
    /// Leaves the place of a control empty instead of taking it out of the window.
    func isPresent(_ isPresent: Bool) -> some View { opacity(isPresent ? 1 : 0).disabled(!isPresent) }
}

private struct Backdrop: View {
    var body: some View {
        LinearGradient(
            colors: [Color(red: 0.17, green: 0.165, blue: 0.15), Color(red: 0.09, green: 0.088, blue: 0.08)],
            startPoint: .top, endPoint: .bottom
        )
    }
}

private struct StepDots: View {
    let step: Introduction.Step

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Introduction.Step.allCases, id: \.self) { each in
                Capsule()
                    .fill(.primary.opacity(each == step ? 0.9 : 0.22))
                    .frame(width: each == step ? 20 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(step.rawValue + 1) of \(Introduction.Step.allCases.count)")
    }
}

// MARK: - Steps

private struct ShortcutChoices: View {
    let introduction: Introduction

    var body: some View {
        VStack(spacing: Space.m) {
            HStack(spacing: Space.s) {
                ForEach(ShortcutSet.allCases, id: \.self) { set in
                    ChoiceCard(choice: set, isSelected: introduction.choice == set) { introduction.choose(set) }
                }
            }
            TakenShortcuts(introduction: introduction).isPresent(introduction.choice == .macOS)
        }
        .animation(.snappy(duration: 0.25), value: introduction.choice)
    }
}

private struct ChoiceCard: View {
    let choice: ShortcutSet
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    Text(verbatim: keys).font(.readout)
                    Spacer()
                    CheckCircle(isOn: isSelected)
                }
                .padding(.bottom, Space.s)
                Text(title).font(.itemTitle)
                Text(detail).font(.itemDetail).foregroundStyle(.secondary)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(isSelected ? 0.14 : isHovered ? 0.1 : 0.06), in: .rect(cornerRadius: Radius.card))
            .overlay { if isSelected { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.accent) } }
            .contentShape(.rect(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var title: LocalizedStringKey {
        switch choice {
        case .macOS: "The ones you know"
        case .separate: "Next to macOS"
        case .none: "None"
        }
    }

    private var detail: LocalizedStringKey {
        switch choice {
        case .macOS: "Replaces macOS"
        case .separate: "Keeps both"
        case .none: "Use the menu bar"
        }
    }

    private var keys: String { choice.shortcuts[.openStage].map { "\($0.symbols.dropLast()) 2–6" } ?? "–" }
}

/// What macOS still answers to, checked off as the user turns it off.
private struct TakenShortcuts: View {
    let introduction: Introduction
    private static let actions: [GlobalAction] = [.captureScreen, .openStage, .record]

    var body: some View {
        HStack(alignment: .center, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Self.actions, id: \.self) { action in
                    let isTaken = introduction.taken.contains(action)
                    HStack(spacing: 6) {
                        Image(systemName: isTaken ? "circle" : "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .contentTransition(.symbolEffect(.replace))
                        Text(verbatim: introduction.shortcuts[action]?.symbols ?? "").monospacedDigit()
                        Text(name(action)).strikethrough(!isTaken).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.itemDetail)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                Button("Keyboard Settings…") { SystemSettings.keyboardShortcuts.open() }.buttonStyle(.glass)
                Text(introduction.taken.isEmpty ? "All yours now" : "Turn them off in Screenshots")
                    .font(.itemDetail)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Space.m)
    }

    /// As System Settings calls them.
    private func name(_ action: GlobalAction) -> LocalizedStringKey {
        switch action {
        case .captureScreen: "Save picture of screen as a file"
        case .openStage: "Save picture of selected area as a file"
        default: "Screenshot and recording options"
        }
    }
}

private struct Exercises: View {
    let introduction: Introduction

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Introduction.Exercise.allCases, id: \.self) { exercise in
                if exercise != .capture { Divider().padding(.leading, 48) }
                HStack(spacing: Space.m) {
                    CheckCircle(isOn: introduction.completed.contains(exercise))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(exercise)).font(.itemTitle)
                        Text(detail(exercise)).font(.itemDetail).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(introduction.shortcuts[exercise.action]?.symbols ?? String(localized: "Try")) {
                        introduction.tryOut(exercise)
                    }
                    .buttonStyle(.glass)
                    .disabled(!introduction.canTry(exercise))
                    .help(introduction.canTry(exercise) ? "Press the shortcut or click here" : "Go back and allow it to see the screen first")
                }
                .padding(.horizontal, Space.m)
                .frame(height: 56)
            }
        }
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: Radius.card))
        .animation(.snappy(duration: 0.25), value: introduction.completed)
    }

    private func title(_ exercise: Introduction.Exercise) -> LocalizedStringKey {
        switch exercise {
        case .capture: "Capture the blue card"
        case .measure: "Measure the gap"
        case .history: "Find the capture again"
        }
    }

    private func detail(_ exercise: Introduction.Exercise) -> LocalizedStringKey {
        switch exercise {
        case .capture: "Drag over it. It waits for you in the corner."
        case .measure: "Point between the cards, click, then press Esc."
        case .history: "Everything you took is in the strip below."
        }
    }
}

private struct FinishingTouches: View {
    @Bindable var introduction: Introduction

    var body: some View {
        VStack(spacing: 0) {
            LoginToggle().padding(Space.m)
            if introduction.hasUpdater {
                Divider().padding(.leading, Space.m)
                Toggle(isOn: $introduction.checksForUpdates) {
                    Text("Check for updates automatically")
                }
                .padding(Space.m)
            }
        }
        .toggleStyle(SwitchRowStyle())
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: Radius.card))
    }
}

private struct SwitchRowStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            Toggle(isOn: configuration.$isOn) {}.toggleStyle(.switch).tint(Color.accent).labelsHidden()
        } label: {
            configuration.label.font(.itemTitle)
        }
    }
}

private struct CheckCircle: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            .symbolRenderingMode(.palette)
            .foregroundStyle(isOn ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.tertiary), Color.accent)
            .font(.title2)
            .contentTransition(.symbolEffect(.replace))
    }
}
