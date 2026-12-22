import AppKit
import SwiftUI

/// Says for a moment what just happened somewhere nobody can see, such as the clipboard.
final class NoticeController {
    private var panel: NSPanel?
    private var end: Task<Void, Never>?

    /// Left out of captures, so that what is said about one never shows up in the next.
    var windowIDs: [CGWindowID] { panel.map { [CGWindowID($0.windowNumber)] } ?? [] }

    func show(_ title: LocalizedStringResource, detail: String? = nil, symbol: String = "checkmark", on screen: NSScreen? = nil) {
        present(NoticeView(title: title, detail: detail, symbol: symbol), on: screen)
        end = Task { [weak self] in
            // Time to read it, too.
            try? await Task.sleep(for: detail == nil ? .seconds(1.6) : .seconds(2.6))
            if !Task.isCancelled { self?.close() }
        }
    }

    /// Stays until something else is shown. Nothing is, when the work ends before anyone would ask what goes on.
    func showProgress(_ title: LocalizedStringResource, on screen: NSScreen? = nil) {
        close()
        end = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.present(NoticeView(title: title, detail: nil, symbol: nil), on: screen) }
        }
    }

    func close() {
        end?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }

    private func present(_ view: NoticeView, on screen: NSScreen?) {
        close()
        guard let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let size = CGSize(width: 520, height: 120)
        let panel = FloatingPanel(
            frame: CGRect(x: area.midX - size.width / 2, y: area.minY + 28, width: size.width, height: size.height),
            content: view.risesIn().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, Space.l)
        )
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        self.panel = panel
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: [String(localized: view.title), view.detail].compactMap(\.self).joined(separator: ". "),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

private struct NoticeView: View {
    let title: LocalizedStringResource
    let detail: String?
    /// Nil while something is still going on.
    let symbol: String?

    var body: some View {
        HStack(spacing: Space.m) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.body.weight(.bold))
                    .foregroundStyle(Color.ink)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor, in: .circle)
            } else {
                ProgressView().controlSize(.small).frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.itemTitle)
                if let detail { Text(verbatim: detail).font(.itemDetail).foregroundStyle(.primary.opacity(0.7)).lineLimit(1).truncationMode(.tail) }
            }
            .frame(maxWidth: 400, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.leading, Space.s + 2)
        .padding(.trailing, Space.xl)
        .frame(minHeight: GlassBar.floatingHeight)
        .glassEffect(.regular, in: .capsule)
    }
}
