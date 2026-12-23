import PixelKit
import SwiftUI

struct EditorView: View {
    let session: EditorSession
    private var model: EditorModel { session.model }

    /// Narrower than this, the toolbar hides Done in its overflow menu.
    static let minSize = CGSize(width: 1180, height: 640)

    var body: some View {
        NavigationSplitView {
            EditorSidebar(session: session)
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 300)
        } detail: {
            EditorCanvas(session: session)
                .ignoresSafeArea()
                .safeAreaBar(edge: .bottom) { actions }
        }
        .navigationTitle(session.record.title)
        .navigationSubtitle(Text(verbatim: outputSize))
        .toolbar { toolbar }
        .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .principal) {
            ForEach([EditorModel.Tool.select, .crop]) { toggle($0) }
        }
        ToolbarSpacer(.fixed, placement: .principal)
        ToolbarItemGroup(placement: .principal) {
            ForEach(EditorModel.Tool.allCases.dropFirst(2)) { toggle($0) }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { session.finish() }
                .buttonStyle(MainActionStyle())
                .help("Keep the changes and close")
        }
    }

    private func toggle(_ tool: EditorModel.Tool) -> some View {
        Toggle(isOn: .init(get: { model.tool == tool }, set: { _ in model.tool = tool })) {
            Label { Text(tool.title) } icon: {
                Image(systemName: tool.symbol).foregroundStyle(model.tool == tool ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.primary))
            }
        }
        .help(Text("\(Text(tool.title)) (\(String(tool.key).uppercased()))"))
    }

    private var actions: some View {
        GlassEffectContainer {
            HStack(spacing: Space.s) {
                Label("Drag to any app", systemImage: "hand.draw")
                    .font(.itemTitle)
                    .padding(.horizontal, Space.l)
                    .frame(height: 36)
                    .overlay {
                        Capsule().strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])).padding(3)
                    }
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .contentShape(.capsule)
                    .onDrag { session.dragFile().flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
                Group {
                    ShareLink(item: ShareableShot(file: session.dragFile), preview: SharePreview(session.record.title))
                    Button("Pin", systemImage: "pin") { session.pin() }.help("Keep on top of other windows")
                    Button("Save", systemImage: "square.and.arrow.down") { session.save() }
                        .help("Save (⌘S), or choose where and as what (⇧⌘S)")
                        .contextMenu { Button("Save As…") { session.saveAs() } }
                    Button("Copy for an Agent", systemImage: "terminal") { session.handOff() }
                        .help("Keep the changes, close, and copy a message that lets an agent find this")
                    Button("Copy Text", systemImage: "text.viewfinder") { session.copyText() }.help("Copy the text of the picture")
                    Button("Copy", systemImage: "doc.on.doc") { session.copy() }.help("Copy (⌘C)")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.extraLarge)
            }
        }
        .padding(.vertical, Space.m)
    }

    private var outputSize: String {
        let size = model.renderer.layout(
            imageWidth: model.image.width, imageHeight: model.image.height, document: model.document
        ).canvas
        return "\(Int(size.width)) × \(Int(size.height)) px"
    }
}

/// Writes the file only when an app actually receives it.
private struct ShareableShot: Transferable {
    let file: @MainActor @Sendable () -> URL?

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .image) { shot in
            guard let url = await shot.file() else { throw CocoaError(.fileWriteUnknown) }
            return SentTransferredFile(url)
        }
    }
}

private struct EditorSidebar: View {
    let session: EditorSession
    private var model: EditorModel { session.model }

    var body: some View {
        List(selection: .init(get: { model.document.backdrop.fill }, set: { fill in
            if let fill { model.setBackdrop { $0.fill = fill } }
        })) {
            if model.tool == .crop { crop } else if model.tool == .redaction || model.styled?.isRedaction == true { redaction } else if showsStyle { style }
            if model.tool == .redaction, let privacy = model.privacy { SuggestionList(model: model, privacy: privacy) }
            backdrop
            if model.document.hasMeasurements || model.tool == .measure { measurements }
        }
        .listStyle(.sidebar)
    }

    private var showsStyle: Bool {
        switch model.styled?.content {
        case .some where model.selection.count > 1: return true
        case .redaction, .spotlight, .distance, .bounds, .guide: return false
        case .some: return true
        case nil: break
        }
        return switch model.tool {
        case .select, .crop, .redaction, .spotlight, .measure: false
        default: true
        }
    }

    private var currentStyle: Layer.Style { model.styled?.style ?? model.style }

    private var crop: some View {
        Section("Crop") {
            Text("Drag over what should stay.").foregroundStyle(.secondary)
            Button("Show Everything") { model.resetCrop() }.disabled(model.document.crop == nil)
        }
        .selectionDisabled()
    }

    private var redaction: some View {
        Section("Redact") {
            Picker("Look", selection: .init(
                get: { model.styled.map(\.style.isFilled) ?? model.redactsSolid }, set: { model.setRedactsSolid($0) }
            )) {
                Text("Pixelated").tag(false)
                Text("Solid").tag(true)
            }
            .pickerStyle(.segmented)
            .tint(Color.quietSelection)
            .labelsHidden()
            .help("Both leave nothing of what they cover. The blocks are made up.")
        }
        .selectionDisabled()
    }

    private var style: some View {
        Section("Style") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 8) {
                ForEach(LayerColor.allCases, id: \.self) { color in
                    Button { model.setStyle { $0.color = color } } label: {
                        Circle()
                            .fill(Color(cgColor: color.cgColor))
                            .strokeBorder(.primary.opacity(0.2))
                            .padding(3)
                            .overlay { if currentStyle.color == color { Circle().strokeBorder(.primary, lineWidth: 2) } }
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(color.title))
                    .accessibilityAddTraits(currentStyle.color == color ? .isSelected : [])
                }
            }
            SliderRow(
                title: "Size", value: Text(verbatim: "\(Int(currentStyle.lineWidth))"), range: 1 ... 16,
                position: .init(get: { currentStyle.lineWidth }, set: { width in
                    model.previewStyle { $0.lineWidth = width.rounded() }
                }), commit: model.commitPreview
            )
            if canFill {
                Toggle("Filled", isOn: .init(get: { currentStyle.isFilled }, set: { isFilled in
                    model.setStyle { $0.isFilled = isFilled }
                }))
            }
            if canDrawByHand {
                Toggle("Hand-Drawn", isOn: .init(get: { currentStyle.isHandDrawn }, set: { isHandDrawn in
                    model.setStyle { $0.isHandDrawn = isHandDrawn }
                }))
            }
            if let selected = model.selected, selected.takesNote {
                Button { model.write(selected.id) } label: {
                    LabeledContent(selected.label == nil ? "Add Note" : "Edit Note") { Text(verbatim: "↩") }
                }
            }
        }
        .selectionDisabled()
    }

    private var canFill: Bool {
        switch model.styled?.content {
        case .rectangle, .ellipse, .text: true
        case .some: false
        case nil: [.rectangle, .ellipse, .text].contains(model.tool)
        }
    }

    private var canDrawByHand: Bool {
        switch model.styled?.content {
        case .highlight, .freehand: model.styled?.label != nil
        case .some: true
        case nil: model.tool != .highlight && model.tool != .freehand
        }
    }

    private var backdrop: some View {
        Section("Backdrop") {
            ForEach([Backdrop.Fill.wallpaper, .blurredWallpaper, .windowColor, .transparent, .none], id: \.self) { fill in
                Label { Text(fill.title) } icon: { BackdropSwatch(fill: fill, wallpaper: session.wallpaper) }
            }
            if model.document.backdrop.fill != .none {
                SliderRow(
                    title: "Padding", value: Text(model.document.backdrop.padding, format: .percent.precision(.fractionLength(0))),
                    range: 0 ... 0.25,
                    position: .init(get: { model.document.backdrop.padding }, set: { padding in
                        model.previewBackdrop { $0.padding = padding }
                    }), commit: model.commitPreview
                )
                .selectionDisabled()
                Picker("Ratio", selection: .init(get: { model.document.backdrop.ratio }, set: { ratio in
                    model.setBackdrop { $0.ratio = ratio }
                })) {
                    ForEach(Backdrop.Ratio.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .selectionDisabled()
            }
        }
    }

    private var measurements: some View {
        Section("Measurements") {
            Picker("Unit", selection: .init(get: { model.document.ruler }, set: model.setRuler)) {
                ForEach(model.rulers, id: \.self) { Text(verbatim: $0.unit.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .tint(Color.quietSelection)
        }
        .selectionDisabled()
    }
}

private struct SliderRow: View {
    let title: LocalizedStringKey
    let value: Text
    let range: ClosedRange<CGFloat>
    @Binding var position: CGFloat
    let commit: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                value.monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $position, in: range) { isEditing in
                if !isEditing { commit() }
            }
            .labelsHidden()
            .tint(Color.accent)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct BackdropSwatch: View {
    let fill: Backdrop.Fill
    let wallpaper: CGImage?

    var body: some View {
        switch fill {
        case .wallpaper: framed(picture)
        case .blurredWallpaper: framed(picture.blur(radius: 3))
        case .windowColor: framed(Color(red: 0.8, green: 0.87, blue: 0.99))
        case .transparent: framed(Image(systemName: "checkerboard.rectangle").resizable().foregroundStyle(.secondary))
        case .none: framed(Color.clear)
        }
    }

    private func framed(_ content: some View) -> some View {
        content
            .frame(width: 26, height: 18)
            .clipShape(.rect(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.2)) }
    }

    @ViewBuilder private var picture: some View {
        if let wallpaper {
            Image(decorative: wallpaper, scale: 1).resizable().aspectRatio(contentMode: .fill)
        } else {
            Image(systemName: "photo")
        }
    }
}

private extension EditorModel.Tool {
    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .crop: "crop"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .counter: "1.circle"
        case .highlight: "highlighter"
        case .freehand: "pencil"
        case .redaction: "rectangle.fill"
        case .spotlight: "rays"
        case .measure: "ruler"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .select: "Select"
        case .crop: "Crop"
        case .arrow: "Arrow"
        case .line: "Line"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .text: "Text"
        case .counter: "Counter"
        case .highlight: "Highlight"
        case .freehand: "Pencil"
        case .redaction: "Redact"
        case .spotlight: "Spotlight"
        case .measure: "Measure"
        }
    }
}

private extension Backdrop.Fill {
    var title: LocalizedStringResource {
        switch self {
        case .wallpaper: "Wallpaper"
        case .blurredWallpaper: "Blurred"
        case .windowColor: "Window color"
        case .transparent: "Transparent"
        case .none: "No backdrop"
        }
    }
}

private extension Backdrop.Ratio {
    var title: LocalizedStringResource {
        switch self {
        case .automatic: "Automatic"
        case .wide: "16:9"
        case .classic: "4:3"
        case .square: "1:1"
        }
    }
}

private extension LayerColor {
    var title: LocalizedStringResource {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .blue: "Blue"
        case .purple: "Purple"
        case .black: "Black"
        case .white: "White"
        }
    }
}
