import AppKit
import PixelKit
import SwiftUI

/// Runs a scrolling capture over the live screen: an outline around the region and a small control next to it.
final class ScrollController {
    private let capturer: any ScreenCapturing
    private var panels: [NSPanel] = []
    private var decision: CheckedContinuation<Bool, Never>?

    init(capturer: any ScreenCapturing) {
        self.capturer = capturer
    }

    var isRunning: Bool { decision != nil }

    /// Returns the joined image, or nil when the user cancels.
    func run(_ region: PixelRect, on display: FrozenDisplay, excluding windows: [CGWindowID]) async -> CGImage? {
        let session = ScrollSession(region: region)
        let area = CGRect(
            x: display.frame.minX + CGFloat(region.x) / display.scale,
            y: display.frame.maxY - CGFloat(region.maxY) / display.scale,
            width: CGFloat(region.width) / display.scale, height: CGFloat(region.height) / display.scale
        )
        panels = [outline(area), control(session, beside: area, in: display.frame)]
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

    private func outline(_ area: CGRect) -> NSPanel {
        let panel = makePanel(frame: area.insetBy(dx: -2, dy: -2))
        panel.ignoresMouseEvents = true
        // The dark hairline keeps the yellow one visible on a white page.
        panel.contentView = NSHostingView(
            rootView: Rectangle().strokeBorder(Color.ink.opacity(0.35))
                .overlay { Rectangle().strokeBorder(Color.accentColor).padding(1) }
        )
        return panel
    }

    private func control(_ session: ScrollSession, beside area: CGRect, in screen: CGRect) -> NSPanel {
        let size = ScrollControl.size
        // Next to the region when there is room, otherwise over it. Captures leave this panel out anyway.
        let x = if area.maxX + 12 + size.width <= screen.maxX {
            area.maxX + 12
        } else if area.minX - 12 - size.width >= screen.minX {
            area.minX - 12 - size.width
        } else {
            area.maxX - 12 - size.width
        }
        let y = min(max(area.midY - size.height / 2, screen.minY + 12), screen.maxY - size.height - 40)
        let panel = makePanel(frame: CGRect(origin: CGPoint(x: x, y: y), size: size))
        panel.isMovableByWindowBackground = true
        panel.contentView = NSHostingView(rootView: ScrollControl(
            session: session, finish: { [weak self] in self?.decide(true) }, cancel: { [weak self] in self?.decide(false) }
        ))
        return panel
    }

    private func makePanel(frame: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }
}

private struct ScrollControl: View {
    static let size = CGSize(width: 212, height: 380)
    let session: ScrollSession
    let finish: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: Space.m) {
            RoundedRectangle(cornerRadius: Radius.card)
                .fill(.primary.opacity(0.08))
                .overlay(alignment: .bottom) {
                    if let preview = session.preview {
                        Image(decorative: preview, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .clipShape(.rect(cornerRadius: Radius.card))
            Text(verbatim: "\(session.width) × \(session.height)").font(.readout)
            Label(message, systemImage: isWarning ? "exclamationmark.triangle.fill" : "arrow.down")
                .font(.itemDetail)
                .foregroundStyle(.primary.opacity(isWarning ? 1 : 0.7))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 34)
            HStack(spacing: Space.s) {
                Button("Cancel", systemImage: "xmark", action: cancel).help("Cancel")
                Button("Undo", systemImage: "arrow.uturn.backward") { Task { await session.undo() } }
                    .disabled(!session.canUndo)
                    .help("Remove the last stretch")
                Spacer()
                Button("Done", action: finish).buttonStyle(PillButtonStyle(isProminent: true))
            }
            .labelStyle(.iconOnly)
            .buttonStyle(PillButtonStyle())
        }
        .padding(Space.l)
        .frame(width: Self.size.width, height: Self.size.height)
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.panel))
        // The keyboard stays with the app being scrolled, so this panel never becomes key.
        .environment(\.appearsActive, true)
    }

    private var isWarning: Bool {
        switch session.status {
        case .lost, .ambiguous, .full, .failed: true
        case .waiting, .capturing: false
        }
    }

    private var message: LocalizedStringKey {
        switch session.status {
        case .waiting: "Scroll down slowly"
        case .capturing: "Capturing"
        case .lost: "Paused. Scroll back to where it stopped"
        case .ambiguous: "Paused. This part looks the same everywhere"
        case .full: "This is as long as it gets"
        case .failed: "The screen stopped responding"
        }
    }
}
