import AppKit
import SwiftUI

/// How macOS takes an app into the list of those that can see the screen.
enum ScreenAccessRoute {
    /// The app is dropped on the list.
    case drop
    /// Since macOS 27.3 the list takes no drops, and an app that asks is neither shown nor listed. What is left is the
    /// + button under the list.
    case choose

    init(_ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        self = (version.majorVersion, version.minorVersion) >= (27, 3) ? .choose : .drop
    }
}

/// Opens the list in System Settings and stays under that window with the app in hand, ready to be dropped.
final class ScreenAccessGuide {
    @Observable
    final class Progress {
        var isDropped = false
    }

    private let route: ScreenAccessRoute
    private let isAllowed: () -> Bool
    private var task: Task<Void, Never>?
    /// The window of System Settings, in AppKit's global coordinates.
    private var settingsFrame = CGRect.null

    init(route: ScreenAccessRoute = ScreenAccessRoute(), isAllowed: @escaping () -> Bool) {
        self.route = route
        self.isAllowed = isAllowed
    }

    /// Comes out of the window that asked for it, when there is one.
    func show(from origin: CGRect?) {
        close()
        SystemSettings.screenRecording.open()
        task = Task { await stayUnderSettings(comingFrom: origin) }
    }

    func close() {
        task?.cancel()
        task = nil
    }

    private func stayUnderSettings(comingFrom origin: CGRect?) async {
        let progress = Progress()
        let panel = FloatingPanel(
            frame: CGRect(origin: .zero, size: ScreenAccessView.size),
            content: ScreenAccessView(
                route: route, progress: progress,
                didDrop: { [unowned self] point in if settingsFrame.contains(point) { progress.isDropped = true } },
                close: { [unowned self] in close() }
            )
        )
        defer { panel.orderOut(nil) }
        var window: SettingsWindow?
        var hasArrived = false
        // Nobody tells when a window of another app moves.
        for tick in 0... {
            guard !Task.isCancelled else { return }
            if tick % 30 == 0, isAllowed() { return NSApp.activate() }
            window = SettingsWindow.current(after: window)
            if let window, let screen = window.screen {
                settingsFrame = window.frame
                let frame = Self.frame(under: window.frame, in: screen.visibleFrame)
                if !hasArrived {
                    await arrive(panel, at: frame, from: origin)
                    hasArrived = true
                } else {
                    if panel.frame != frame { panel.setFrame(frame, display: true) }
                    if panel.isVisible != Self.isInFront { panel.isVisible ? panel.orderOut(nil) : panel.orderFrontRegardless() }
                }
            } else if hasArrived {
                guard SettingsWindow.isRunning else { return }
                panel.orderOut(nil)
            } else if tick > 300 {
                return
            }
            try? await Task.sleep(for: .milliseconds(33))
        }
    }

    private func arrive(_ panel: NSPanel, at frame: CGRect, from origin: CGRect?) async {
        let start = origin.map { CGPoint(x: $0.midX - frame.width / 2, y: $0.midY) } ?? CGPoint(x: frame.minX, y: frame.minY - 24)
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(CGRect(origin: isStill ? frame.origin : start, size: frame.size), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        await NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.55
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    /// Under the list, which is to the right of the sidebar, and over the lower end of a window without room under it.
    static func frame(under settings: CGRect, in screen: CGRect) -> CGRect {
        let gap: CGFloat = 12, sidebar: CGFloat = 230
        let size = ScreenAccessView.size
        let x = (settings.minX + sidebar + settings.maxX - size.width) / 2
        return CGRect(
            x: min(max(x, screen.minX + gap), screen.maxX - size.width - gap),
            y: max(settings.minY - gap - size.height, screen.minY + gap),
            width: size.width, height: size.height
        )
    }

    /// Out of the way of any other app. The questions macOS asks in between don't count as one.
    private static var isInFront: Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.activationPolicy == .regular else { return true }
        return app == .current || app.bundleIdentifier == SettingsWindow.bundleIdentifier
    }
}

/// The main window of System Settings. Where a window is can be read without any permission.
private struct SettingsWindow {
    static let bundleIdentifier = "com.apple.systempreferences"

    let id: CGWindowID
    let frame: CGRect

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty }

    var screen: NSScreen? {
        NSScreen.screens.max { area(of: $0.frame) < area(of: $1.frame) }
    }

    private func area(of screen: CGRect) -> CGFloat {
        let shared = screen.intersection(frame)
        return shared.isNull ? 0 : shared.width * shared.height
    }

    /// The same window as before while it is open, because a sheet or a file chooser can be larger.
    static func current(after previous: Self?) -> Self? {
        guard let process = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.processIdentifier,
              let top = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]]
        else { return nil }
        let windows = list.compactMap { window -> Self? in
            guard window[kCGWindowOwnerPID] as? pid_t == process, window[kCGWindowLayer] as? Int == 0,
                  let id = window[kCGWindowNumber] as? CGWindowID, let bounds = window[kCGWindowBounds],
                  let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary), frame.height > 200
            else { return nil }
            return Self(id: id, frame: CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height))
        }
        return windows.first { $0.id == previous?.id } ?? windows.max { $0.frame.height < $1.frame.height }
    }
}

struct ScreenAccessView: View {
    static let size = CGSize(width: 440, height: 144)

    let route: ScreenAccessRoute
    let progress: ScreenAccessGuide.Progress
    /// Where on the screen the app was let go, when something took it.
    let didDrop: (CGPoint) -> Void
    let close: () -> Void

    @State private var isDragging = false
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: Space.m) {
            HStack(spacing: Space.m) {
                Image(systemName: symbol)
                    .symbolEffect(.wiggle.up, options: .repeat(.periodic(delay: 1.6)), isActive: symbol == "arrow.up")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.body.weight(.bold))
                    .foregroundStyle(Color.ink)
                    .frame(width: 30, height: 30)
                    .background(Color.accentColor, in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.itemTitle)
                    Text(detail).font(.itemDetail).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(PillButtonStyle(isQuiet: true))
                    .pointerOnly()
            }
            HStack(spacing: Space.s) {
                tile
                Button("Reopen", action: AppRelaunch.perform)
                    .buttonStyle(PillButtonStyle(isProminent: progress.isDropped))
                    .pointerOnly()
                    .help("The permission counts from the next time the app opens")
            }
        }
        .padding(Space.l)
        .frame(width: Self.size.width, height: Self.size.height)
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.panel))
        .animation(.snappy(duration: 0.25), value: progress.isDropped)
        .animation(.snappy(duration: 0.2), value: isDragging)
    }

    private var tile: some View {
        HStack(spacing: Space.m) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
            Text(verbatim: FileManager.default.displayName(atPath: Bundle.main.bundlePath)).font(.itemTitle).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "line.3.horizontal").font(.title3).foregroundStyle(.tertiary)
        }
        .opacity(isDragging ? 0.3 : 1)
        .padding(.leading, Space.s)
        .padding(.trailing, Space.m)
        .frame(maxHeight: .infinity)
        .background(.primary.opacity(isHovered || isDragging ? 0.14 : 0.08), in: .rect(cornerRadius: Radius.card))
        .overlay { AppDragSource(isDragging: $isDragging, didDrop: didDrop) }
        .onHover { isHovered = $0 }
        .accessibilityElement()
        .accessibilityLabel("PixelShot, to be dragged into the list")
    }

    private var symbol: String {
        progress.isDropped ? "checkmark" : route == .drop ? "arrow.up" : "plus"
    }

    private var title: LocalizedStringKey {
        if progress.isDropped { return "Confirm it with macOS" }
        return route == .drop ? "Drag PixelShot into the list above" : "Click + under the upper list"
    }

    private var detail: LocalizedStringKey {
        if progress.isDropped { return "Then reopen PixelShot" }
        return route == .drop ? "Its switch turns on by itself" : "Then choose PixelShot, or drop it on that window"
    }
}

/// Drags the app itself, the way the Finder does.
private struct AppDragSource: NSViewRepresentable {
    @Binding var isDragging: Bool
    let didDrop: (CGPoint) -> Void

    func makeNSView(context: Context) -> Source { Source() }

    func updateNSView(_ view: Source, context: Context) {
        view.dragDidChange = { isDragging = $0 }
        view.didDrop = didDrop
    }

    final class Source: NSView, NSDraggingSource {
        var dragDidChange: (Bool) -> Void = { _ in }
        var didDrop: (CGPoint) -> Void = { _ in }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // Taken here, so that the drag doesn't move the window.
        override func mouseDown(with event: NSEvent) {}

        override func mouseDragged(with event: NSEvent) {
            guard let icon = NSApp.applicationIconImage else { return }
            let pointer = convert(event.locationInWindow, from: nil)
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(CGRect(x: pointer.x - 32, y: pointer.y - 32, width: 64, height: 64), contents: icon)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

        func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) { dragDidChange(true) }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragDidChange(false)
            if !operation.isEmpty { didDrop(screenPoint) }
        }
    }
}
