import AppKit
import Observation
import SwiftUI

/// Gives the user time to get the screen ready before a capture or a recording starts.
final class CountdownController {
    enum Purpose {
        case photo, video
    }

    private var panel: FloatingPanel?
    private var task: Task<Bool, Never>?

    var isRunning: Bool { task != nil }
    /// The control can still be on screen right after it closes, so the capture that follows leaves it out.
    private(set) var windowIDs: [CGWindowID] = []

    /// Returns false when the user cancels.
    func run(_ seconds: Int, for purpose: Purpose, under area: CGRect, in screen: CGRect) async -> Bool {
        let remaining = Remaining(seconds: seconds)
        let task = Task {
            while remaining.seconds > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return false }
                remaining.seconds -= 1
            }
            return true
        }
        self.task = task
        let panel = FloatingPanel(
            frame: FloatingPanel.frame(of: CountdownControl.size, under: area, in: screen),
            content: CountdownControl(remaining: remaining, purpose: purpose, cancel: cancel)
        )
        panel.isMovableByWindowBackground = true
        panel.orderFrontRegardless()
        self.panel = panel
        windowIDs = [CGWindowID(panel.windowNumber)]
        let isComplete = await task.value
        panel.orderOut(nil)
        self.panel = nil
        self.task = nil
        return isComplete
    }

    func cancel() { task?.cancel() }

    @Observable
    final class Remaining {
        var seconds: Int

        init(seconds: Int) { self.seconds = seconds }
    }
}

struct CountdownControl: View {
    static let size = CGSize(width: 300, height: GlassBar.floatingHeight)
    let remaining: CountdownController.Remaining
    let purpose: CountdownController.Purpose
    let cancel: () -> Void

    var body: some View {
        FloatingBar {
            Image(systemName: purpose == .video ? "video" : "camera").foregroundStyle(.primary.opacity(0.7))
            Text(purpose == .video ? "Recording in" : "Capturing in").font(.itemTitle)
            Spacer(minLength: 0)
            Text(verbatim: "\(remaining.seconds)")
                .font(.readout)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: remaining.seconds)
                .padding(.trailing, Space.s)
        } action: {
            Button("Cancel", action: cancel).buttonStyle(GlassButtonStyle(height: GlassBar.floatingHeight)).pointerOnly()
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}
