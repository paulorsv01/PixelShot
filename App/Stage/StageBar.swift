import PixelKit
import SwiftUI

/// The floating bar: what to do with the frozen screen, what of it, and what to do next.
struct StageBar: View {
    let model: StageModel
    let preferences: Preferences
    let footprint: Footprint

    /// Where the bar has something on the screen. Its view is as large as the stage.
    final class Footprint {
        fileprivate nonisolated static let space = "StageBar"
        fileprivate(set) var groups = CGRect.zero
        fileprivate(set) var accessory = CGRect.zero

        func contains(_ point: CGPoint) -> Bool { groups.contains(point) || accessory.contains(point) }
    }

    /// How wide the bar is for a picture. Its leading edge stays where that centers it, so that the first group never
    /// moves away from the pointer when another choice changes the rest.
    static let width = GlassChoices<Purpose>.choiceWidth * 8 + Space.xs * 4 + GlassBar.height * 2 + GlassBar.gap * 3
    static let margin: CGFloat = 20

    enum Purpose {
        case photo, video, text, measure, compare
    }

    enum Target {
        case area, window, screen, scroll
    }

    /// What changes the shape of the bar.
    private struct Shape: Equatable {
        let mode: StageModel.Mode
        let medium: StageModel.Medium
        let hasAction: Bool
        let target: Target?
        let isShowingOptions: Bool
        let isSettingScale: Bool
        let unit: Ruler.Unit
        let sensitivity: EdgeDetector.Sensitivity
    }

    private var shape: Shape {
        Shape(
            mode: model.mode, medium: model.medium, hasAction: model.recordingTarget != nil || model.measuredBounds != nil, target: target,
            isShowingOptions: model.isShowingOptions, isSettingScale: model.isSettingScale, unit: model.ruler.unit,
            sensitivity: model.sensitivity
        )
    }

    var body: some View {
        GeometryReader { stage in
            HStack(spacing: 0) {
                // Gives way on a small display, where the whole bar matters more than its place.
                Color.clear
                    .frame(maxWidth: max(0, (stage.size.width - Self.width) / 2 - Self.margin), maxHeight: 0)
                    .layoutPriority(1)
                bar
            }
            .animation(.snappy(duration: 0.3), value: shape)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .coordinateSpace(.named(Footprint.space))
        // The stage may cover several displays, and only one of them has the keyboard.
        .environment(\.appearsActive, true)
    }

    private var bar: some View {
        GlassEffectContainer(spacing: GlassBar.gap) {
            // On top of the bar and not in a stack with it, so that nothing that opens there can move the bar.
            groups
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Footprint.space)) } action: { footprint.groups = $0 }
                .overlay(alignment: Alignment(horizontal: model.isShowingOptions ? .options : .center, vertical: .top)) {
                    // The stack stays when there is nothing in it, and then has no size.
                    VStack { accessory }
                        .fixedSize()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Footprint.space)) } action: { footprint.accessory = $0 }
                        .alignmentGuide(.top) { [gap = Space.m] in $0[.bottom] + gap }
                }
        }
        .padding(Self.margin)
        .risesIn()
    }

    /// What there is to say or to set about the current choice.
    @ViewBuilder private var accessory: some View {
        if let request = model.request {
            notice(request)
        } else if model.isShowingOptions {
            StageOptions(preferences: preferences, model: model)
                .glassEffectTransition(.materialize)
                .alignmentGuide(.options) { $0[.trailing] }
                .transition(.scale(scale: 0.92, anchor: .bottomTrailing).combined(with: .opacity))
        } else if model.isSettingScale {
            ScaleField(model: model)
        } else if model.mode == .measure, model.drag == nil, let contrast = model.contrast {
            ContrastReadout(contrast: contrast, copied: model.copiedColor, copy: model.copy)
        } else {
            StageHint(model: model)
        }
    }

    /// Without this, a screen that freezes by itself would look like a fault.
    private func notice(_ request: StageModel.Request) -> some View {
        HStack(spacing: Space.l) {
            Label(
                request.proposal == nil ? "A command is waiting for a capture" : "A command wants to capture this",
                systemImage: "terminal"
            )
            .font(.itemTitle)
            HStack(spacing: Space.m) {
                if request.proposal != nil { KeyHint(key: "↩", title: "Allow") }
                KeyHint(key: "esc", title: "Refuse")
            }
        }
        .modifier(Caption())
    }

    // MARK: - Groups

    private var groups: some View {
        HStack(spacing: GlassBar.gap) {
            GlassChoices(choices: purposes, selection: purpose, select: select)
            switch model.mode {
            case .measure:
                GlassChoices(choices: units, selection: model.ruler.unit) { model.select($0) }
                GlassChoices(choices: edges, selection: model.sensitivity) { model.sensitivity = $0 }
            case .reference: if let reference = model.reference { ReferenceControls(reference: reference, model: model) }
            case .text: EmptyView()
            case .area, .window, .scroll: GlassChoices(choices: targets, selection: target, select: select)
            }
            if model.request == nil, model.mode.allowsVideo { optionsButton }
            action
            Button("Close", systemImage: "xmark") { model.press(.escape) }
                .labelStyle(.iconOnly)
                .buttonStyle(GlassButtonStyle())
                .pointerOnly()
                .help("Close (Esc)")
        }
        .fixedSize()
    }

    private var purpose: Purpose {
        switch model.mode {
        case .text: .text
        case .measure: .measure
        case .reference: .compare
        case .area, .window, .scroll: model.medium == .video ? .video : .photo
        }
    }

    private var purposes: [GlassChoices<Purpose>.Choice] {
        var choices: [GlassChoices<Purpose>.Choice] = [
            .init(value: .photo, title: "Photo", icon: .symbol("camera"), help: "Take a picture (V)"),
            .init(value: .measure, title: "Measure", icon: .symbol("ruler"), help: "Measure (M)"),
        ]
        // A command only ever gets a picture.
        if model.request == nil {
            choices.insert(contentsOf: [
                .init(value: .video, title: "Video", icon: .symbol("video"), help: "Record a video (V)"),
                .init(value: .text, title: "Text", icon: .symbol("text.viewfinder"), help: "Copy text (T)"),
            ], at: 1)
        }
        if model.reference != nil {
            choices.append(.init(value: .compare, title: "Compare", icon: .symbol("square.on.square.dashed"), help: "Compare with the pasted picture (⌘V)"))
        }
        return choices
    }

    private func select(_ purpose: Purpose) {
        switch purpose {
        case .photo: model.select(.photo)
        case .video: model.select(.video)
        case .text: model.select(.text)
        case .measure: model.select(.measure)
        case .compare: model.select(.reference)
        }
    }

    private var target: Target? {
        switch model.mode {
        case .area: model.recordsDisplay ? .screen : .area
        case .window: .window
        case .scroll: .scroll
        case .text, .measure, .reference: nil
        }
    }

    private var targets: [GlassChoices<Target>.Choice] {
        var choices: [GlassChoices<Target>.Choice] = [
            .init(value: .area, title: "Area", icon: areaIcon, help: "Drag over an area"),
            .init(value: .window, title: "Window", icon: .symbol("macwindow"), help: "Click a window (Space)"),
            .init(value: .screen, title: "Screen", icon: .symbol("display"), help: "The whole display (Return)"),
        ]
        if model.medium == .photo {
            choices.append(.init(value: .scroll, title: "Scrolling", icon: .symbol("arrow.up.and.down.text.horizontal"), help: "A page that scrolls (S)"))
        }
        return choices
    }

    /// What the area is held to is said here, where it takes no room.
    private var areaIcon: GlassChoices<Target>.Icon {
        let shape = preferences.areaShape
        guard model.request == nil, shape.kind != .free else { return .symbol("rectangle.dashed") }
        return .text(shape.size.map { "\($0.width)×\($0.height)" } ?? shape.kind.name)
    }

    private func select(_ target: Target) {
        switch target {
        case .area: model.select(.area)
        case .window: model.select(.window)
        case .screen: model.selectDisplay()
        case .scroll: model.select(.scroll)
        }
    }

    private let units: [GlassChoices<Ruler.Unit>.Choice] = [
        .init(value: .px, title: "Pixels", icon: .text("px"), help: "Pixels of the image (U)"),
        .init(value: .pt, title: "Points", icon: .text("pt"), help: "Points of the display (U)"),
        .init(value: .dp, title: "Android", icon: .text("dp"), help: "Android dp. Click again to change the scale"),
    ]

    private let edges: [GlassChoices<EdgeDetector.Sensitivity>.Choice] = [
        .init(value: .low, title: EdgeDetector.Sensitivity.low.title, icon: .edge(1), help: "Stop only at clear edges, and go past shadows and thin borders ([)"),
        .init(value: .medium, title: EdgeDetector.Sensitivity.medium.title, icon: .edge(0.5), help: "Stop where something begins, and go past gradients and soft shadows ([ or ])"),
        .init(value: .high, title: EdgeDetector.Sensitivity.high.title, icon: .edge(0.2), help: "Stop at everything, even at lines that can barely be seen (])"),
    ]

    /// Drags and clicks take a picture right away. Only what can still change waits for this.
    @ViewBuilder private var action: some View {
        if model.recordingTarget != nil {
            Button("Record", systemImage: "record.circle") { model.confirm() }
                .labelStyle(.titleAndIcon)
                .buttonStyle(GlassButtonStyle(tint: .accent))
                .pointerOnly()
                .help("Record (Return)")
        } else if let measured = model.measuredBounds {
            Button { model.confirm() } label: {
                Label(model.ruler.label(width: measured.width, height: measured.height), systemImage: "camera")
                    .monospacedDigit()
            }
            .buttonStyle(GlassButtonStyle(tint: .accent))
            .pointerOnly()
            .help("Capture what was measured (Return)")
        }
    }

    /// Also shows at a glance what is on, since sound and a countdown surprise whoever forgot about them. Everything has its place
    /// even when it is off, so that turning it on moves nothing.
    private var optionsButton: some View {
        Button { model.isShowingOptions.toggle() } label: {
            HStack(spacing: Space.s) {
                if model.medium == .video {
                    source("mic", isOn: preferences.recording.microphoneID != nil).accessibilityLabel("Microphone on")
                    source("speaker.wave.2", isOn: preferences.recording.recordsSystemAudio).accessibilityLabel("System audio on")
                    source("web.camera", isOn: preferences.recording.cameraID != nil).accessibilityLabel("Camera on")
                }
                Image(systemName: "slider.horizontal.3").accessibilityLabel("Options")
                    .overlay(alignment: .topTrailing) {
                        if preferences.delay > 0 { countdown.offset(x: 14, y: -11) }
                    }
            }
        }
        .buttonStyle(GlassButtonStyle())
        .pointerOnly()
        .help("Options")
        .alignmentGuide(.options) { $0[.trailing] }
    }

    private func source(_ symbol: String, isOn: Bool) -> some View {
        Image(systemName: symbol)
            .symbolVariant(isOn ? .fill : .none)
            .opacity(isOn ? 1 : 0.35)
            .frame(width: 26)
            .accessibilityHidden(!isOn)
    }

    private var countdown: some View {
        Text("\(preferences.delay) s")
            .font(.caption.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 5)
            .frame(minHeight: 16)
            .background(Color.accent, in: .capsule)
            .fixedSize()
            .accessibilityLabel("Timer")
    }
}

private extension HorizontalAlignment {
    /// The options open over the button that shows them.
    enum Options: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[HorizontalAlignment.center] }
    }

    static let options = HorizontalAlignment(Options.self)
}

/// A line of text over the bar.
private struct Caption: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Space.l)
            .frame(minHeight: 40)
            .glassEffect(.regular, in: .capsule)
            .glassEffectTransition(.materialize)
    }
}

/// A view of its own because it asks what is under the pointer, and the whole bar would be made again whenever that moves.
private struct StageHint: View {
    let model: StageModel

    var body: some View {
        if let hint { Text(hint).font(.itemTitle).modifier(Caption()) }
    }

    /// Only for gestures that nobody would guess, and gone as soon as there is something on the screen.
    private var hint: LocalizedStringKey? {
        guard model.highlight == nil else { return nil }
        return switch model.mode {
        case .area where model.medium == .video: "Drag over what to record"
        case .window where model.medium == .video: "Click the window to record"
        case .scroll: "Drag over what scrolls"
        case .text: "Click some words or drag around them to copy"
        case .measure where model.measuredBounds == nil: "Click to keep a gap, ⇧ for its other side, drag around something, or press C to copy the color"
        case .reference: "Drag to line it up, or move it pixel by pixel with the arrows"
        default: nil
        }
    }
}

/// Whether what was measured can be read, and with which colours.
private struct ContrastReadout: View {
    let contrast: Contrast
    let copied: PixelColor?
    let copy: (PixelColor) -> Void

    var body: some View {
        HStack(spacing: Space.m) {
            Text(verbatim: "Aa")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color(cgColor: contrast.foreground.cgColor))
                .frame(width: 44, height: 28)
                .background(Color(cgColor: contrast.background.cgColor), in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.2)) }
                .accessibilityHidden(true)
            HStack(spacing: Space.xs) {
                swatch(contrast.foreground)
                Text("on").font(.itemDetail).foregroundStyle(.secondary)
                swatch(contrast.background)
            }
            Text(verbatim: contrast.label).font(.readout)
            Label { Text(level) } icon: { Image(systemName: symbol) }
                .font(.itemTitle)
                .labelIconToTitleSpacing(Space.xs)
                .help("The contrast that WCAG asks for: 4.5 for text, 7 for its strictest level, and 3 for large text and icons.")
        }
        .fixedSize()
        .padding(.leading, -Space.s)
        .modifier(Caption())
    }

    private func swatch(_ color: PixelColor) -> some View {
        Button { copy(color) } label: {
            Text(copied == color ? "Copied" : "\(color.hex)").monospacedDigit()
        }
        .buttonStyle(PillButtonStyle(isQuiet: true))
        .pointerOnly()
        .help("Copy this color")
    }

    private var level: LocalizedStringKey {
        switch contrast.level {
        case .enhanced: "AAA"
        case .text: "AA"
        case .large: "Only large text"
        case .none: "Hard to read"
        }
    }

    private var symbol: String {
        switch contrast.level {
        case .enhanced, .text: "checkmark.circle.fill"
        case .large: "textformat.size.larger"
        case .none: "exclamationmark.triangle.fill"
        }
    }
}

/// Asks how long the last measurement is in dp.
private struct ScaleField: View {
    let model: StageModel
    @State private var length: Double?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Space.m) {
            if let pixels = model.lastLength {
                Text(verbatim: "\(pixels) px =").font(.readout)
                TextField("Length", value: $length, format: .number, prompt: Text(verbatim: "48"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 60)
                    .focused($isFocused)
                    .onSubmit(apply)
                    .onExitCommand { model.press(.escape) }
                    .onAppear { isFocused = true }
                    // Measuring again takes the keyboard away from the field.
                    .onChange(of: pixels) { isFocused = true }
                Text(verbatim: "dp").font(.readout)
                Button("Set", action: apply).buttonStyle(PillButtonStyle(isProminent: true)).pointerOnly()
            } else {
                Text("Measure something with a known size").font(.itemTitle)
            }
        }
        .modifier(Caption())
    }

    private func apply() {
        if let length { model.setScale(length: length) }
    }
}

private struct ReferenceControls: View {
    let reference: StageModel.Reference
    let model: StageModel

    var body: some View {
        HStack(spacing: Space.m) {
            Slider(value: .init(get: { reference.opacity }, set: { opacity in
                model.changeReference { $0.opacity = opacity }
            }), in: 0.1 ... 1) { Text("Opacity") }
                .labelsHidden()
                .tint(Color.accent)
                .frame(width: 110)
                .pointerOnly()
                .disabled(reference.showsDifference)
                .help("Opacity")
            Toggle("Difference", isOn: .init(get: { reference.showsDifference }, set: { shows in
                model.changeReference { $0.showsDifference = shows }
            }))
            .toggleStyle(PillToggleStyle())
            .pointerOnly()
            .help("Show only what differs (D)")
            HStack(spacing: 2) {
                Button("Smaller", systemImage: "minus") { model.press(.character("-")) }
                    .disabled(reference.zoom == StageModel.Reference.zooms.first)
                    .pointerOnly()
                    .help("Smaller (−)")
                Text(verbatim: "\(reference.zoom.formatted())×")
                    .font(.readout)
                    .frame(minWidth: 52)
                Button("Larger", systemImage: "plus") { model.press(.character("+")) }
                    .disabled(reference.zoom == StageModel.Reference.zooms.last)
                    .pointerOnly()
                    .help("Larger (+)")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(PillButtonStyle(isQuiet: true))
            Button("Remove", systemImage: "trash") { model.removeReference() }
                .labelStyle(.iconOnly)
                .buttonStyle(PillButtonStyle(isQuiet: true))
                .pointerOnly()
                .help("Remove the reference (⌫)")
        }
        .padding(.leading, Space.xl)
        .padding(.trailing, Space.m)
        .frame(height: GlassBar.height)
        .glassEffect(.regular, in: .capsule)
    }
}
