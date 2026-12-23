import AVFoundation
import PixelKit
import SwiftUI

/// Cuts a recording, changes how fast it goes and turns it into a movie or a GIF.
struct MovieEditorView: View {
    @Bindable var session: MovieSession

    /// Narrower than this, the controls of the clips and of the export don't fit next to each other.
    static let minSize = CGSize(width: 1080, height: 600)

    var body: some View {
        NavigationSplitView {
            MovieSidebar(session: session).navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 300)
        } detail: {
            picture.safeAreaBar(edge: .bottom) { controls }
        }
        .navigationTitle(session.record.title)
        .navigationSubtitle(Text(verbatim: "\(Int(session.finishedSize.width)) × \(Int(session.finishedSize.height)) px"))
        .toolbar { toolbar }
        .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }

    private var picture: some View {
        MovieSurface(session: session)
            .overlay {
                switch session.tool {
                case .crop:
                    AreaPicker(
                        area: session.edit.look.crop, bounds: session.bounds, ratio: session.cropRatio.value.map(Double.init),
                        change: session.previewCrop, commit: session.endDrag
                    )
                case .zoom:
                    AreaPicker(
                        area: session.zoomArea, bounds: session.bounds, limits: session.zoomBounds,
                        ratio: Double(session.zoomBounds.width) / Double(session.zoomBounds.height),
                        change: session.previewZoomArea, commit: session.endDrag
                    )
                case .cover:
                    let others = session.otherCovers
                    AreaPicker(
                        area: session.cover?.area, bounds: session.bounds, isDimmed: false, others: others.map(\.area),
                        pick: { session.tool = .cover(others[$0].id) }, begin: { session.tool = .cover(nil) },
                        change: session.previewCover, commit: session.endDrag
                    )
                case nil: EmptyView()
                }
            }
            .aspectRatio(session.shownSize, contentMode: .fit)
            .frame(maxWidth: session.shownSize.width / session.record.scale, maxHeight: session.shownSize.height / session.record.scale)
            .clipShape(.rect(cornerRadius: Space.xs))
            .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
            .padding(Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .principal) {
            tool("Crop", symbol: "crop", isOn: session.tool == .crop) { session.tool = $0 ? .crop : nil }
                .help("Crop (C)")
            tool("Zoom", symbol: "plus.magnifyingglass", isOn: session.zoom != nil) { $0 ? session.openZoom() : (session.tool = nil) }
                .help("Zoom in here (Z)")
                .disabled(session.zoom == nil && !session.canZoomHere)
            tool("Redact", symbol: "rectangle.fill", isOn: session.isCovering) { session.tool = $0 ? .cover(nil) : nil }
                .help("Redact (X)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Undo", systemImage: "arrow.uturn.backward") { session.undo() }.disabled(!session.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { session.redo() }.disabled(!session.canRedo)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Button("Use Everything", systemImage: "arrow.counterclockwise") { session.reset() }
                .help("Go back to the recording as it was")
                .disabled(session.isWhole)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { session.finish() }
                .buttonStyle(MainActionStyle())
                .help("Keep the changes and close")
                .disabled(session.progress != nil)
        }
    }

    private func tool(_ title: LocalizedStringKey, symbol: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: .init(get: { isOn }, set: set)) {
            Label { Text(title) } icon: {
                Image(systemName: symbol).foregroundStyle(isOn ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.primary))
            }
        }
    }

    private var controls: some View {
        VStack(spacing: Space.m) {
            HStack(alignment: .top, spacing: Space.m) {
                Button(session.isPlaying ? "Pause" : "Play", systemImage: session.isPlaying ? "pause.fill" : "play.fill") {
                    session.togglePlay()
                }
                .help(session.isPlaying ? "Pause (Space)" : "Play (Space)")
                .labelStyle(.iconOnly)
                .contentTransition(.symbolEffect(.replace))
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.extraLarge)
                .frame(height: MovieTimeline.height)
                VStack(spacing: Space.xs) {
                    MovieTimeline(session: session)
                    if let cover = session.cover {
                        TimeLane.cover(cover, of: session)
                    } else if !session.edit.look.zooms.isEmpty {
                        TimeLane.zooms(of: session)
                    }
                    if !session.edit.look.captions.isEmpty { TimeLane.captions(of: session) }
                }
            }
            HStack(spacing: Space.m) {
                PlayedTime(session: session)
                ClipTools(session: session)
                Spacer(minLength: Space.l)
                ExportControls(session: session)
            }
            .frame(height: 36)
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.l)
    }
}

private struct MovieSidebar: View {
    @Bindable var session: MovieSession

    var body: some View {
        List(selection: .init(get: { session.edit.look.backdrop.fill }, set: { fill in
            if let fill { session.setBackdrop { $0.fill = fill } }
        })) {
            if session.tool == .crop { crop }
            if session.isCovering { redaction }
            zoom
            CaptionSection(session: session)
            // A movie has no transparent pixels.
            BackdropSection(
                backdrop: session.edit.look.backdrop, fills: [.wallpaper, .blurredWallpaper, .windowColor, .gradient, .none], wallpaper: session.wallpaper,
                set: session.setBackdrop, preview: session.previewBackdrop, commit: session.endDrag
            )
        }
        .listStyle(.sidebar)
    }

    private var zoom: some View {
        Section("Zoom") {
            if let zoom = session.zoom {
                SliderRow(
                    title: "Closer", value: Text(verbatim: Double(zoom.scale).times), range: MovieZoom.scales,
                    position: .init(get: { zoom.scale }, set: { session.previewZoomScale(($0 * 20).rounded() / 20) }), commit: session.endDrag
                )
                if session.pointer != nil {
                    Toggle("Follow the Pointer", isOn: .init(get: { zoom.center == nil }, set: session.setZoomFollowsPointer))
                        .help("Turn it off, or drag the frame on the picture, to stay in one place")
                }
                Button("Delete Zoom") { session.removeZoom() }
            } else {
                Button("Zoom In Here") { session.openZoom() }.disabled(!session.canZoomHere)
                Button("Zoom In on Clicks") { session.zoomOnClicks() }
                    .disabled(!session.canZoomOnClicks)
                    .help("Comes closer for every click of the recording, and follows the pointer")
            }
        }
        .selectionDisabled()
    }

    private var redaction: some View {
        Section("Redact") {
            Text("Drag over what nobody should see. When you are done, the original loses it too.")
                .foregroundStyle(.secondary)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
            // What is around it changes while a movie plays, and an old copy of that would stand out.
            RedactionLookPicker(look: $session.redactionLook, looks: [.pixelated, .solid])
            if session.cover != nil {
                Button("Delete Redaction") { session.removeCover() }
                    .help("Drag its ends under the timeline to cover only a part of the recording")
            }
        }
        .selectionDisabled()
    }

    private var crop: some View {
        Section("Crop") {
            Text("Drag over what should stay.").foregroundStyle(.secondary)
            Picker("Ratio", selection: .init(get: { session.cropRatio }, set: session.setCropRatio)) {
                ForEach(Backdrop.Ratio.allCases, id: \.self) { ratio in
                    if ratio == .automatic { Text("Free").tag(ratio) } else { Text(ratio.title).tag(ratio) }
                }
            }
            Button("Show Everything") { session.resetCrop() }.disabled(!session.canResetCrop)
        }
        .selectionDisabled()
    }
}

/// How far into the finished movie it is, and how long that is.
private struct PlayedTime: View {
    let session: MovieSession

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(verbatim: session.playedTime.tenths).font(.readout)
            Text(verbatim: "/ \(session.edit.length.tenths)").font(.itemDetail.monospacedDigit()).foregroundStyle(.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Length")
        .accessibilityValue(Text(verbatim: session.edit.length.tenths))
    }
}

/// What can be done to the clip under the playhead, and the sound of all of them.
private struct ClipTools: View {
    @Bindable var session: MovieSession

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: Space.s) {
                Group {
                    Button("Split", systemImage: "scissors") { session.split() }
                        .help("Split here (S)")
                        .disabled(!session.canSplit)
                    Button("Delete Clip", systemImage: "trash") { session.removeClip() }
                        .help("Take this clip out (⌫)")
                        .disabled(!session.canRemoveClip)
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.circle)
                Menu {
                    Picker("Speed", selection: $session.speed) {
                        ForEach(MovieEdit.speeds, id: \.self) { Text(verbatim: $0.times).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(verbatim: session.speed.times).monospacedDigit()
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("How fast this clip plays")
                .accessibilityLabel("Speed")
                Button(
                    session.edit.isMuted ? "Turn Sound On" : "Turn Sound Off",
                    systemImage: session.edit.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", action: session.toggleSound
                )
                .contentTransition(.symbolEffect(.replace))
                .labelStyle(.iconOnly)
                .buttonBorderShape(.circle)
                .help(session.edit.isMuted ? "Turn the sound on (M)" : "Leave the sound out (M)")
            }
            .buttonStyle(.glass)
            .controlSize(.extraLarge)
        }
    }
}

private struct ExportControls: View {
    @Bindable var session: MovieSession

    var body: some View {
        if let progress = session.progress {
            HStack(spacing: Space.m) {
                Text(session.format == .gif ? "Making the GIF" : "Making the movie").font(.itemDetail).foregroundStyle(.secondary)
                ProgressView(value: progress).tint(Color.accent).frame(width: 180)
                Button("Cancel") { session.cancelExport() }.buttonStyle(.glass).controlSize(.large)
            }
        } else {
            HStack(spacing: Space.m) {
                feedback
                if session.format == .gif { gifOptions } else if !session.movieSizes.isEmpty { movieOptions }
                Segments(values: MovieSession.Format.allCases, selection: $session.format, height: 36) {
                    Text(verbatim: $0 == .gif ? "GIF" : "MP4")
                }
                GlassEffectContainer {
                    HStack(spacing: Space.s) {
                        ShareLink(item: ShareableRecording(session: session), preview: SharePreview(session.record.title))
                        Button("Save", systemImage: "square.and.arrow.down") { session.save() }.help("Save (⌘S)")
                        Button("Copy", systemImage: "doc.on.doc") { session.copy() }.help("Copy (⌘C)")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.extraLarge)
                }
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        if let failure = session.failure {
            Label { Text(verbatim: failure).lineLimit(1) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                .help(Text(verbatim: failure))
        } else if let outcome = session.outcome {
            Label { Text(outcome.title) } icon: { Image(systemName: "checkmark") }
                .font(.itemDetail)
                .foregroundStyle(.secondary)
                .transition(.opacity)
        }
    }

    private var movieOptions: some View {
        Menu {
            Picker("Longest Side", selection: $session.movieSize) {
                Text("Full Size").tag(Int?.none)
                ForEach(session.movieSizes, id: \.self) { Text(verbatim: "\($0) px").tag(Int?.some($0)) }
            }
            .pickerStyle(.inline)
        } label: {
            if let size = session.movieSize { Text(verbatim: "\(size) px").monospacedDigit() } else { Text("Full Size") }
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .controlSize(.large)
        .fixedSize()
        .help("Smaller movies make smaller files")
    }

    private var gifOptions: some View {
        Menu {
            Picker("Longest Side", selection: $session.gif.maxPixels) {
                ForEach(MovieSession.gifSizes, id: \.self) { Text(verbatim: "\($0) px").tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Frames per Second", selection: $session.gif.framesPerSecond) {
                ForEach(MovieSession.gifRates, id: \.self) { Text(verbatim: "\($0) fps").tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Text(verbatim: "\(session.gif.maxPixels) px · \(session.gif.framesPerSecond) fps").monospacedDigit()
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .controlSize(.large)
        .fixedSize()
        .help("Smaller and slower GIFs make smaller files")
    }
}

private extension MovieSession.Outcome {
    var title: LocalizedStringKey {
        switch self {
        case let .copied(bytes): "Copied · \(bytes.formatted(.byteCount(style: .file)))"
        case let .saved(bytes): "Saved · \(bytes.formatted(.byteCount(style: .file)))"
        }
    }
}

/// Writes the file only when an app actually receives it.
private struct ShareableRecording: Transferable {
    let session: MovieSession

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .gif) { try await SentTransferredFile($0.session.file()) }
            .exportingCondition { recording in MainActor.assumeIsolated { recording.session.format == .gif } }
        FileRepresentation(exportedContentType: .mpeg4Movie) { try await SentTransferredFile($0.session.file()) }
            .exportingCondition { recording in MainActor.assumeIsolated { recording.session.format == .movie } }
    }
}

// MARK: - Picture

private struct MovieSurface: NSViewRepresentable {
    let session: MovieSession

    func makeNSView(context _: Context) -> MovieView { MovieView(session) }
    func updateNSView(_: MovieView, context _: Context) {}
}

/// Shows the movie and takes the keys of the window.
private final class MovieView: NSView {
    private let session: MovieSession

    init(_ session: MovieSession) {
        self.session = session
        super.init(frame: .zero)
        let layer = AVPlayerLayer(player: session.player)
        layer.videoGravity = .resizeAspect
        self.layer = layer
        wantsLayer = true
        setAccessibilityLabel(String(localized: "Recording"))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.initialFirstResponder = self
        window?.makeFirstResponder(self)
    }

    override func mouseDown(with _: NSEvent) {
        window?.makeFirstResponder(self)
        session.togglePlay()
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return super.keyDown(with: event) }
        let isFast = event.modifierFlags.contains(.shift)
        switch event.specialKey {
        case .leftArrow: return session.step(by: isFast ? -10 : -1)
        case .rightArrow: return session.step(by: isFast ? 10 : 1)
        case .delete, .deleteForward: 
            if session.zoom != nil { return session.removeZoom() }
            return session.isCovering ? session.removeCover() : session.removeClip()
        case .carriageReturn, .enter where session.tool != nil: return session.tool = nil
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case " ": session.togglePlay()
        case "i": session.startHere()
        case "o": session.endHere()
        case "s": session.split()
        case "m": session.toggleSound()
        case "c": session.tool = session.tool == .crop ? nil : .crop
        case "z": session.zoom == nil ? session.openZoom() : (session.tool = nil)
        case "x": session.tool = session.isCovering ? nil : .cover(nil)
        case "b": session.toggleBackdrop()
        case "\u{1B}" where session.tool != nil: session.tool = nil
        default: super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": session.copy()
        case "s": session.save()
        case "z": event.modifierFlags.contains(.shift) ? session.redo() : session.undo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
