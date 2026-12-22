import AVFoundation
import PixelKit
import SwiftUI

/// Cuts the ends of a recording and turns it into a movie or a GIF.
struct TrimView: View {
    @Bindable var session: TrimSession

    static let minSize = CGSize(width: 760, height: 520)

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
                ToolbarItem(placement: .primaryAction) {
                    Button("Use Everything", systemImage: "arrow.uturn.backward") { session.reset() }
                        .help("Use the whole recording again")
                        .disabled(session.isWhole)
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { session.finish() }
                        .buttonStyle(.glassProminent)
                        .help("Keep the trim and close")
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
                Timeline(session: session)
            }
            HStack(spacing: Space.m) {
                TrimReadout(session: session)
                Spacer(minLength: Space.l)
                ExportControls(session: session)
            }
            .frame(height: 36)
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.l)
    }
}

/// The length that stays, and where it starts and ends in the recording.
private struct TrimReadout: View {
    let session: TrimSession

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(verbatim: tenths(session.range.upperBound - session.range.lowerBound)).font(.readout)
            Text(verbatim: "\(tenths(session.range.lowerBound)) – \(tenths(session.range.upperBound))")
                .font(.itemDetail.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Length")
        .accessibilityValue(Text(verbatim: tenths(session.range.upperBound - session.range.lowerBound)))
    }
}

private func tenths(_ seconds: TimeInterval) -> String {
    Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1)))
}

private struct ExportControls: View {
    @Bindable var session: TrimSession

    var body: some View {
        if let progress = session.progress {
            HStack(spacing: Space.m) {
                Text(session.format == .gif ? "Making the GIF" : "Making the movie").font(.itemDetail).foregroundStyle(.secondary)
                ProgressView(value: progress).frame(width: 180)
                Button("Cancel") { session.cancelExport() }.buttonStyle(.glass).controlSize(.large)
            }
        } else {
            HStack(spacing: Space.m) {
                feedback
                if session.format == .gif { gifOptions }
                Picker("Format", selection: $session.format) {
                    Text(verbatim: "MP4").tag(TrimSession.Format.movie)
                    Text(verbatim: "GIF").tag(TrimSession.Format.gif)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.large)
                .fixedSize()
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
                ForEach(TrimSession.gifSizes, id: \.self) { Text(verbatim: "\($0) px").tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Frames per Second", selection: $session.gif.framesPerSecond) {
                ForEach(TrimSession.gifRates, id: \.self) { Text(verbatim: "\($0) fps").tag($0) }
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

private extension TrimSession.Outcome {
    var title: LocalizedStringKey {
        switch self {
        case let .copied(bytes): "Copied · \(bytes.formatted(.byteCount(style: .file)))"
        case let .saved(bytes): "Saved · \(bytes.formatted(.byteCount(style: .file)))"
        }
    }
}

/// Writes the file only when an app actually receives it.
private struct ShareableRecording: Transferable {
    let session: TrimSession

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .gif) { try await SentTransferredFile($0.session.file()) }
            .exportingCondition { recording in MainActor.assumeIsolated { recording.session.format == .gif } }
        FileRepresentation(exportedContentType: .mpeg4Movie) { try await SentTransferredFile($0.session.file()) }
            .exportingCondition { recording in MainActor.assumeIsolated { recording.session.format == .movie } }
    }
}

// MARK: - Timeline

/// Frames of the recording with a handle on each end of what stays.
private struct Timeline: View {
    let session: TrimSession

    private enum Grip { case start, end, playhead }
    @State private var grip: Grip?
    @State private var width: CGFloat = 0

    private static let height: CGFloat = 48
    private static let handle: CGFloat = 14
    private var scale: TimelineScale { TimelineScale(width: width, inset: Self.handle, duration: session.duration) }

    var body: some View {
        let start = scale.x(session.range.lowerBound), end = scale.x(session.range.upperBound)
        ZStack(alignment: .leading) {
            filmstrip
            shade(from: Self.handle, to: start)
            shade(from: end, to: width - Self.handle)
            Playhead(session: session, scale: scale)
            frame.frame(width: max(0, end - start) + Self.handle * 2).offset(x: start - Self.handle)
            handle(.leading, at: start - Self.handle, value: session.range.lowerBound, set: session.setStart)
            handle(.trailing, at: end, value: session.range.upperBound, set: session.setEnd)
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged(drag).onEnded { _ in grip = nil })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: Int(width / 100)) {
            guard width > 0 else { return }
            let aspect = CGFloat(session.record.pixelWidth) / CGFloat(session.record.pixelHeight)
            // Very narrow recordings would ask for hundreds of pictures.
            await session.loadFilmstrip(count: min(40, max(4, Int((width / (Self.height * aspect)).rounded(.up)))), height: Int(Self.height) * 2)
        }
    }

    private var filmstrip: some View {
        HStack(spacing: 0) {
            ForEach(Array(session.filmstrip.enumerated()), id: \.offset) { _, image in
                Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFill() }.clipped()
            }
        }
        .frame(height: Self.height)
        .background(.quaternary)
        .clipShape(.rect(cornerRadius: Space.xs))
        .padding(.horizontal, Self.handle)
        .accessibilityHidden(true)
    }

    private func shade(from: CGFloat, to: CGFloat) -> some View {
        Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, to - from)).offset(x: from).allowsHitTesting(false)
    }

    /// Neutral until something is cut, so that yellow means there is a trim.
    private var tint: AnyShapeStyle { session.isWhole ? AnyShapeStyle(.gray) : AnyShapeStyle(.tint) }

    private var frame: some View {
        RoundedRectangle(cornerRadius: Space.s).strokeBorder(tint, lineWidth: 2).allowsHitTesting(false)
    }

    private func handle(
        _ side: HorizontalEdge, at x: CGFloat, value: TimeInterval, set: @escaping (TimeInterval) -> Void
    ) -> some View {
        UnevenRoundedRectangle(cornerRadii: side == .leading
            ? .init(topLeading: Space.s, bottomLeading: Space.s) : .init(bottomTrailing: Space.s, topTrailing: Space.s))
            .fill(tint)
            .overlay {
                Capsule().fill(session.isWhole ? AnyShapeStyle(.white) : AnyShapeStyle(Color.ink)).frame(width: 2, height: 16)
            }
            .frame(width: Self.handle)
            .offset(x: x)
            .pointerStyle(.frameResize(position: side == .leading ? .leading : .trailing))
            .accessibilityElement()
            .accessibilityLabel(side == .leading ? "Start" : "End")
            .accessibilityValue(Text(verbatim: tenths(value)))
            .accessibilityAdjustableAction { set(value + ($0 == .increment ? 0.1 : -0.1)) }
    }

    private func drag(_ drag: DragGesture.Value) {
        if grip == nil {
            let x = drag.startLocation.x, start = scale.x(session.range.lowerBound), end = scale.x(session.range.upperBound)
            // A little more than the handle itself, since missing it would move the playhead instead.
            grip = (start - Self.handle * 1.5 ... start + 2).contains(x) ? .start
                : (end - 2 ... end + Self.handle * 1.5).contains(x) ? .end : .playhead
        }
        switch grip {
        // Handles are held by their middle, which sits outside the moment they mark.
        case .start: session.setStart(scale.seconds(drag.location.x + Self.handle / 2))
        case .end: session.setEnd(scale.seconds(drag.location.x - Self.handle / 2))
        case .playhead, nil: session.scrub(to: scale.seconds(drag.location.x))
        }
    }
}

struct TimelineScale {
    let width: CGFloat
    /// Room on each side, where the handles go when nothing is cut.
    let inset: CGFloat
    let duration: TimeInterval

    func x(_ seconds: TimeInterval) -> CGFloat {
        inset + (duration > 0 ? seconds / duration : 0) * max(0, width - inset * 2)
    }

    func seconds(_ x: CGFloat) -> TimeInterval {
        let length = width - inset * 2
        return length > 0 ? min(max((x - inset) / length, 0), 1) * duration : 0
    }
}

/// Apart from the timeline, because it moves with every frame.
private struct Playhead: View {
    let session: TrimSession
    let scale: TimelineScale

    var body: some View {
        Rectangle()
            .fill(.white)
            .frame(width: 2)
            .shadow(color: .black.opacity(0.6), radius: 1)
            .offset(x: scale.x(session.position) - 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Picture

private struct MovieSurface: NSViewRepresentable {
    let session: TrimSession

    func makeNSView(context _: Context) -> MovieView { MovieView(session) }
    func updateNSView(_: MovieView, context _: Context) {}
}

/// Shows the movie and takes the keys of the window.
private final class MovieView: NSView {
    private let session: TrimSession

    init(_ session: TrimSession) {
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
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case " ": session.togglePlay()
        case "i": session.setStart(session.position)
        case "o": session.setEnd(session.position)
        default: super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": session.copy()
        case "s": session.save()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
