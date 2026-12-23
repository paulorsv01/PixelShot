import AppKit
import PixelKit
import SwiftUI

/// Runs a scrolling capture over the live screen. The area stays lit, the picture grows next to it, and the control is
/// the same bar that a recording has.
final class ScrollController {
    private let capturer: any ScreenCapturing
    private var panels: [FloatingPanel] = []
    private var decision: CheckedContinuation<Bool, Never>?

    init(capturer: any ScreenCapturing) {
        self.capturer = capturer
    }

    var isRunning: Bool { decision != nil }

    /// Returns the joined image, or nil when the user cancels.
    func run(_ region: PixelRect, on display: FrozenDisplay, excluding windows: [CGWindowID]) async -> CGImage? {
        let area = display.screenRect(region)
        let strip = Self.stripFrame(beside: area, in: display.visibleFrame)
        let session = ScrollSession(region: region, previewRatio: strip.height / strip.width)
        panels = [
            .shade(around: area, in: display.frame), .outline(area),
            FloatingPanel(frame: strip, content: ScrollStrip(session: session)), control(session, under: area, in: display.visibleFrame),
        ]
        // Scrolling goes through everything but the control.
        panels.dropLast().forEach { $0.ignoresMouseEvents = true }
        panels.forEach { $0.orderFrontRegardless() }
        let hidden = windows + panels.map { CGWindowID($0.windowNumber) }
        let capture = Task {
            await session.consume(capturer.frames(of: region, on: display.id, scale: display.scale, excluding: hidden))
        }
        let isAccepted = await withCheckedContinuation { decision = $0 }
        capture.cancel()
        panels.forEach { $0.orderOut(nil) }
        panels = []
        return isAccepted ? await session.finish() : nil
    }

    func finish() { decide(true) }

    private func decide(_ isAccepted: Bool) {
        decision?.resume(returning: isAccepted)
        decision = nil
    }

    private func control(_ session: ScrollSession, under area: CGRect, in screen: CGRect) -> FloatingPanel {
        let panel = FloatingPanel(frame: FloatingPanel.frame(of: ScrollControl.size, under: area, in: screen), content: ScrollControl(
            session: session, finish: { [weak self] in self?.decide(true) }, cancel: { [weak self] in self?.decide(false) }
        ))
        panel.isMovableByWindowBackground = true
        return panel
    }

    /// Next to the area and as tall as it, on the side with room. Without any, over the area: captures leave it out.
    static func stripFrame(beside area: CGRect, in screen: CGRect) -> CGRect {
        let gap: CGFloat = 12, width: CGFloat = 132
        let shown = area.intersection(screen)
        let x = if area.maxX + gap + width <= screen.maxX {
            area.maxX + gap
        } else if area.minX - gap - width >= screen.minX {
            area.minX - gap - width
        } else {
            shown.maxX - gap - width
        }
        let height = min(max(shown.height, 160), 560)
        return CGRect(x: x, y: max(shown.maxY - height, screen.minY), width: width, height: height)
    }
}

/// What was joined so far. It comes out like paper, and the line shows where the next part goes.
private struct ScrollStrip: View {
    let session: ScrollSession

    var body: some View {
        GeometryReader { strip in
            let height = min(CGFloat(session.height) / CGFloat(session.width) * strip.size.width, strip.size.height)
            // The part that no longer fits is the one that came first.
            let growing: Alignment = session.growsUp ? .top : .bottom
            Color(white: 0.2)
                .overlay(alignment: growing) {
                    if let preview = session.preview {
                        Image(decorative: preview, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .overlay(alignment: growing) {
                    Rectangle().fill(Color.accent).frame(height: 1).opacity(session.status.isWarning ? 0 : 1)
                }
                .frame(height: height)
                .clipShape(.rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.2)) }
                .mask {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(height < strip.size.height ? 1 : 0), location: 0), .init(color: .black, location: 0.18),
                    ], startPoint: session.growsUp ? .bottom : .top, endPoint: session.growsUp ? .top : .bottom)
                }
                .opacity(session.status.isWarning ? 0.6 : 1)
                .animation(.smooth(duration: 0.2), value: height)
        }
        .animation(.smooth(duration: 0.2), value: session.status)
        .accessibilityHidden(true)
    }
}

struct ScrollControl: View {
    static let size = CGSize(width: 440, height: GlassBar.floatingHeight)
    let session: ScrollSession
    let finish: () -> Void
    let cancel: () -> Void

    var body: some View {
        FloatingBar {
            Group {
                if session.status == .capturing {
                    Text(verbatim: "\(session.width) × \(session.height)")
                        .font(.readout)
                        .contentTransition(.numericText(value: Double(session.height)))
                } else {
                    Label(message, systemImage: session.status.isWarning ? "exclamationmark.triangle.fill" : "arrow.up.and.down")
                        .font(.itemTitle)
                        .symbolEffect(.wiggle.down, options: .repeat(.periodic(delay: 1.6)), isActive: session.status == .waiting)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Group {
                Button("Undo", systemImage: "arrow.uturn.backward") { Task { await session.undo() } }
                    .disabled(!session.canUndo)
                    .help("Remove the last stretch")
                Button("Cancel", systemImage: "xmark", action: cancel).help("Cancel")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(PillButtonStyle(isQuiet: true))
            .pointerOnly()
        } action: {
            Button("Done", action: finish)
                .buttonStyle(GlassButtonStyle(tint: .accent, height: GlassBar.floatingHeight))
                .pointerOnly()
        }
        .animation(.snappy(duration: 0.25), value: session.status)
        .animation(.snappy(duration: 0.25), value: session.height)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var message: LocalizedStringKey {
        switch session.status {
        case .waiting, .capturing: "Scroll slowly, up or down"
        case .lost: "Scroll back to where it stopped"
        case .ambiguous: "This part looks the same everywhere"
        case .full: "This is as long as it gets"
        case .failed: "The screen stopped responding"
        }
    }
}
