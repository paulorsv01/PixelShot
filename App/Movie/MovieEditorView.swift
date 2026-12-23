import AVFoundation
import PixelKit
import SwiftUI

/// Cuts a recording, changes how fast it goes and turns it into a movie or a GIF.
struct MovieEditorView: View {
    @Bindable var session: MovieSession

    static let minSize = CGSize(width: 860, height: 520)

    var body: some View {
        MovieSurface(session: session)
            .aspectRatio(CGSize(width: session.record.pixelWidth, height: session.record.pixelHeight), contentMode: .fit)
            .frame(
                maxWidth: CGFloat(session.record.pixelWidth) / session.record.scale,
                maxHeight: CGFloat(session.record.pixelHeight) / session.record.scale
            )
            .clipShape(.rect(cornerRadius: Space.xs))
            .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
            .padding(Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom) { controls }
            .navigationTitle(session.record.title)
            .navigationSubtitle(Text(verbatim: "\(session.record.pixelWidth) × \(session.record.pixelHeight) px"))
            .toolbar {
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
            .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }

    private var controls: some View {
        VStack(spacing: Space.m) {
            HStack(spacing: Space.m) {
                Button(session.isPlaying ? "Pause" : "Play", systemImage: session.isPlaying ? "pause.fill" : "play.fill") {
                    session.togglePlay()
                }
                .help(session.isPlaying ? "Pause (Space)" : "Play (Space)")
                .labelStyle(.iconOnly)
                .contentTransition(.symbolEffect(.replace))
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.extraLarge)
                MovieTimeline(session: session)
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
                if session.format == .gif { gifOptions }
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
        case .delete, .deleteForward: return session.removeClip()
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case " ": session.togglePlay()
        case "i": session.startHere()
        case "o": session.endHere()
        case "s": session.split()
        case "m": session.toggleSound()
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
