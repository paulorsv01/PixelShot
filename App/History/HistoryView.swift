import AVKit
import PixelKit
import SwiftUI

struct HistoryView: View {
    enum Filter: CaseIterable {
        case all, recordings, measurements, scrolling, favorites

        var title: LocalizedStringKey {
            switch self {
            case .all: "All"
            case .recordings: "Recordings"
            case .measurements: "Measurements"
            case .scrolling: "Scrolling"
            case .favorites: "Favorites"
            }
        }

        func includes(_ record: ShotRecord) -> Bool {
            switch self {
            case .all: true
            case .recordings: record.isRecording
            case .measurements: record.document.hasMeasurements
            case .scrolling: record.kind == .scroll
            case .favorites: record.isFavorite
            }
        }
    }

    let library: ShotLibrary
    let actions: HistoryActions
    @State private var filter = Filter.all
    @State private var query = ""
    @State var selection = HistorySelection()
    @State private var isPreviewing = false
    @State private var renaming: ShotRecord?
    @State private var newName = ""
    @FocusState private var isStripFocused: Bool

    private var visible: [ShotRecord] { library.records.filter { filter.includes($0) && library.matches($0, query) } }
    private var selected: ShotRecord? { selected(in: visible) }
    /// More than one, in the order in which they were chosen. Empty when there is only one.
    private var several: [ShotRecord] { selection.hasSeveral ? selection.ids.compactMap(library.record) : [] }

    private func selected(in visible: [ShotRecord]) -> ShotRecord? {
        let id = selection.current(in: visible.map(\.id))
        return visible.first { $0.id == id }
    }

    var body: some View {
        // Once for everything below, because it looks through the text of every capture.
        let visible = visible
        let selected = selected(in: visible)
        VStack(spacing: Space.m) {
            header
            if visible.isEmpty { empty } else { strip(visible, selected: selected) }
            footer(selected, several: several)
        }
        .padding(.vertical, Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.panel))
        .risesIn()
        .focusEffectDisabled()
        .background {
            // In the search field ⌘C belongs to the text.
            Button("Copy") { if let selected { actions.copy(selected.id) } }
                .keyboardShortcut("c")
                .disabled(!isStripFocused)
                .hidden()
        }
        .onAppear { isStripFocused = true }
        .onChange(of: visible.map(\.id)) { _, ids in
            selection.keep(ids)
        }
        .alert("Rename capture", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let renaming { perform { try await library.rename(renaming.id, to: newName) } } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack {
            Segments(values: Filter.allCases, selection: $filter, height: 32) { Text($0.title) }
            Spacer()
            SearchField(text: $query, prompt: String(localized: "Search app, name or text")) { isStripFocused = true }
                .frame(width: 240)
        }
        .padding(.horizontal, Space.l)
    }

    private func strip(_ visible: [ShotRecord], selected: ShotRecord?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Space.l) {
                    ForEach(visible) { record in
                        HistoryCard(
                            record: record, library: library, query: query,
                            isSelected: record.id == selected?.id || selection.ids.contains(record.id),
                            position: selection.position(of: record.id)
                        )
                        .id(record.id)
                        .onTapGesture(count: 2) { actions.edit(record.id) }
                        .simultaneousGesture(TapGesture().onEnded {
                            choose(record, in: visible)
                            isStripFocused = true
                        })
                        .onDrag { actions.dragFile(record.id).flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
                        .contextMenu { menu(record) }
                        .popover(isPresented: previewBinding(record), arrowEdge: .top) {
                            HistoryPreview(record: record, library: library)
                        }
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.xs)
            }
            .scrollIndicators(.never)
            .focusable()
            .focused($isStripFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                move(by: press.key == .leftArrow ? -1 : 1)
                withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(selection.ids.last) }
                return .handled
            }
            .onKeyPress(action: handle)
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(library.records.isEmpty ? "No captures yet" : "Nothing found", systemImage: "photo.on.rectangle")
        } description: {
            Text(library.records.isEmpty ? "Press ⌘⇧4 to capture something." : "Clear the search or pick another filter.")
        }
        .frame(maxHeight: .infinity)
    }

    /// The size of what is selected and what can be done with it, by mouse or by key.
    private func footer(_ selected: ShotRecord?, several: [ShotRecord]) -> some View {
        HStack(spacing: Space.xs) {
            if !several.isEmpty {
                Text("\(several.count) selected").font(.readout)
                Spacer()
                if canJoin(several) {
                    action("Join Side by Side", key: "H") { join(isStacked: false) }
                    action("Join in a Column", key: "V") { join(isStacked: true) }
                }
                action("Delete", key: "⌫") { delete(several) }
            } else if let selected {
                Text(verbatim: "\(selected.pixelWidth) × \(selected.pixelHeight)").font(.readout)
                if let length = selected.length {
                    Text(verbatim: length).font(.itemDetail).monospacedDigit().foregroundStyle(.primary.opacity(0.7)).padding(.leading, Space.xs)
                }
                Spacer()
                action(selected.isRecording ? "Trim" : "Edit", key: "↩") { actions.edit(selected.id) }
                action("Copy", key: "⌘C") { actions.copy(selected.id) }
                if !selected.isRecording { action("Copy Text", key: "T") { actions.copyText(selected.id) } }
                action("Copy for an Agent", key: "A") { actions.handOff(selected.id) }
                if !selected.isRecording { action("Compare", key: "B") { actions.compare(selected.id) } }
                action(selected.isRecording ? "Play" : "Preview", key: String(localized: "Space")) { togglePreview(selected) }
                action(selected.isFavorite ? "Unfavorite" : "Favorite", key: "F") {
                    perform { try await library.toggleFavorite(selected.id) }
                }
                action("Delete", key: "⌫") { delete([selected]) }
            }
        }
        .frame(height: 28)
        .padding(.horizontal, Space.l)
    }

    private func action(_ title: LocalizedStringKey, key: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { KeyHint(key: key, title: title) }
            .buttonStyle(PillButtonStyle(isQuiet: true))
            // The keys keep working on the strip after a click.
            .pointerOnly()
    }

    @ViewBuilder private func menu(_ record: ShotRecord) -> some View {
        if selection.position(of: record.id) != nil {
            if canJoin(several) {
                Button("Join Side by Side", systemImage: "rectangle.split.2x1") { join(isStacked: false) }
                Button("Join in a Column", systemImage: "rectangle.split.1x2") { join(isStacked: true) }
                Divider()
            }
            Button("Delete", systemImage: "trash", role: .destructive) { delete(several) }
        } else {
            menuOfOne(record)
        }
    }

    @ViewBuilder private func menuOfOne(_ record: ShotRecord) -> some View {
        Button(record.isRecording ? "Trim" : "Edit", systemImage: record.isRecording ? "scissors" : "pencil") { actions.edit(record.id) }
        Button("Copy", systemImage: "doc.on.doc") { actions.copy(record.id) }
        if !record.isRecording { Button("Copy Text", systemImage: "text.viewfinder") { actions.copyText(record.id) } }
        Button("Copy for an Agent", systemImage: "terminal") { actions.handOff(record.id) }
        if !record.isRecording { Button("Compare with Previous", systemImage: "square.split.2x1") { actions.compare(record.id) } }
        Divider()
        Button("Save", systemImage: "square.and.arrow.down") { actions.save(record.id) }
        Button("Save As…", systemImage: "folder") { actions.saveAs(record.id) }
        Button("Pin", systemImage: "pin") { actions.pin(record.id) }
        Divider()
        Button(record.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: "star") {
            perform { try await library.toggleFavorite(record.id) }
        }
        Button("Rename…", systemImage: "character.cursor.ibeam") { startRenaming(record) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { delete([record]) }
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        guard let selected else { return .ignored }
        guard !selection.hasSeveral else { return handleSeveral(press) }
        switch press.key {
        case .return: actions.edit(selected.id)
        case .space: togglePreview(selected)
        case .delete, .deleteForward: delete([selected])
        case "c": actions.copy(selected.id)
        case "t" where !selected.isRecording: actions.copyText(selected.id)
        case "a": actions.handOff(selected.id)
        case "b" where !selected.isRecording: actions.compare(selected.id)
        case "f": perform { try await library.toggleFavorite(selected.id) }
        default: return .ignored
        }
        return .handled
    }

    private func handleSeveral(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .delete, .deleteForward: delete(several)
        case "h" where canJoin(several): join(isStacked: false)
        case "v" where canJoin(several): join(isStacked: true)
        default: return .ignored
        }
        return .handled
    }

    /// As in the Finder: ⌘ adds one and ⇧ everything up to it.
    private func choose(_ record: ShotRecord, in visible: [ShotRecord]) {
        let visible = visible.map(\.id)
        if NSEvent.modifierFlags.contains(.command) {
            selection.toggle(record.id, in: visible)
        } else if NSEvent.modifierFlags.contains(.shift) {
            selection.extend(to: record.id, in: visible)
        } else {
            selection.choose(record.id)
        }
    }

    private func canJoin(_ records: [ShotRecord]) -> Bool { !records.contains(where: \.isRecording) }

    private func join(isStacked: Bool) { actions.join(selection.ids, isStacked) }

    private func togglePreview(_ record: ShotRecord) {
        selection.choose(record.id)
        isPreviewing.toggle()
    }

    private func move(by step: Int) {
        let visible = visible
        guard let selected = selected(in: visible), let index = visible.firstIndex(of: selected) else { return }
        selection.choose(visible[min(max(index + step, 0), visible.count - 1)].id)
    }

    private func delete(_ records: [ShotRecord]) {
        let visible = visible
        let index = visible.firstIndex(where: records.contains) ?? 0
        let neighbors = visible.filter { !records.contains($0) }
        selection.choose(neighbors.isEmpty ? nil : neighbors[min(index, neighbors.count - 1)].id)
        perform { for record in records { try await library.delete(record.id) } }
    }

    private func startRenaming(_ record: ShotRecord) {
        newName = record.name ?? ""
        renaming = record
    }

    private func previewBinding(_ record: ShotRecord) -> Binding<Bool> {
        Binding { isPreviewing && selection.ids == [record.id] } set: { if !$0 { isPreviewing = false } }
    }

    private func perform(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { NSApp.presentError(error) }
        }
    }
}

private struct HistoryCard: View {
    let record: ShotRecord
    let library: ShotLibrary
    let query: String
    let isSelected: Bool
    /// Its place among several that are selected.
    let position: Int?
    @State private var image: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Rectangle()
                .fill(.primary.opacity(0.06))
                .overlay { picture }
                .overlay(alignment: .bottomTrailing) {
                    if let length = record.length { LengthBadge(length: length).padding(Space.s) }
                }
                .overlay(alignment: .topLeading) {
                    if let position {
                        Text(verbatim: "\(position)").font(.itemTitle).monospacedDigit().foregroundStyle(Color.ink)
                            .frame(minWidth: 22, minHeight: 22)
                            .background(Color.accent, in: .capsule)
                            .padding(Space.s)
                    }
                }
                .frame(width: 210, height: 128)
                .clipShape(.rect(cornerRadius: Radius.card))
                .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(.primary.opacity(0.12)) }
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: Radius.card + 2).strokeBorder(Color.accent, lineWidth: 2).padding(-2)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.xs) {
                    Text(record.title).font(.itemTitle).lineLimit(1)
                    if record.isFavorite { Image(systemName: "star.fill").imageScale(.small).foregroundStyle(.primary.opacity(0.7)) }
                }
                Text(snippet ?? caption).font(.itemDetail).foregroundStyle(.primary.opacity(0.7)).lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .frame(width: 210, alignment: .leading)
        .contentShape(.rect)
        .task(id: library.revisions[record.id] ?? 0) { image = await library.thumbnail(record.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Fills the card, except for captures so tall or wide that most of them would be cut off.
    @ViewBuilder private var picture: some View {
        if let image {
            let ratio = CGFloat(image.width) / CGFloat(image.height)
            let fits = ratio < 0.8 || ratio > 3.2
            Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: fits ? .fit : .fill)
                .padding(fits ? Space.s : 0)
        }
    }

    /// What was found on the picture, when the names don't already explain why it is here.
    private var snippet: String? {
        guard !query.isEmpty, !record.matches(query), let text = library.texts[record.id],
              let range = query.split(separator: " ").lazy.compactMap({ text.localizedStandardRange(of: $0) }).first else { return nil }
        let line = text[..<range.lowerBound].lastIndex { $0.isNewline || $0 == "\t" }.map(text.index(after:)) ?? text.startIndex
        // Not so far into a long line that what was found would be cut off.
        let start = text.distance(from: line, to: range.lowerBound) > 16 ? text.index(range.lowerBound, offsetBy: -12) : line
        let end = text[range.upperBound...].firstIndex { $0.isNewline || $0 == "\t" } ?? text.endIndex
        return (start == line ? "“" : "“…") + text[start ..< end] + "”"
    }

    private var caption: String {
        let date = record.createdAt.formatted(.relative(presentation: .named))
        return [record.appName, date].compactMap(\.self).joined(separator: ", ")
    }
}

private struct HistoryPreview: View {
    let record: ShotRecord
    let library: ShotLibrary
    @State private var image: CGImage?
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                MoviePlayer(player: player)
            } else if let image {
                Image(decorative: image, scale: record.scale).resizable().aspectRatio(contentMode: .fit)
            } else {
                ProgressView()
            }
        }
        .frame(width: 720, height: 460)
        .padding(8)
        .task {
            if record.isRecording {
                player = AVPlayer(url: library.store.movieURL(record))
                player?.play()
            } else {
                image = try? await library.rendered(record)
            }
        }
        .onDisappear { player?.pause() }
    }
}

/// SwiftUI's own `VideoPlayer` crashes in an app that doesn't link AVKit for another reason.
struct MoviePlayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) { view.player = player }
}

/// The system search field, with its magnifier and clear button. SwiftUI only offers it inside a toolbar.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let onSubmit: () -> Void

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.controlSize = .large
        field.sendsSearchStringImmediately = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField

        init(parent: SearchField) { self.parent = parent }

        @objc func changed(_ field: NSSearchField) { parent.text = field.stringValue }

        func control(_: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline) || selector == #selector(NSResponder.moveDown) else { return false }
            parent.onSubmit()
            return true
        }
    }
}
