import AppKit
import SwiftUI
import Testing
@testable import PixelShot

/// What was drawn or trimmed is only in its window until somebody keeps it.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct CaptureWindowsTests {
    private final class Work {
        var isChanged = true
        var isStored = false
        var canBeStored = true
    }

    private let windows = CaptureWindows()

    init() {
        // How long a sheet takes to come and go.
        UserDefaults.standard.register(defaults: ["NSWindowResizeTime": 0.001])
    }

    private func open(_ work: Work, didClose: @escaping () -> Void = {}) throws -> NSWindow {
        let title = UUID().uuidString
        windows.open(.init(
            id: UUID(), title: title, size: CGSize(width: 240, height: 180), view: AnyView(EmptyView()),
            hasChanges: { work.isChanged },
            commit: {
                guard work.canBeStored else { return false }
                (work.isStored, work.isChanged) = (true, false)
                return true
            },
            didClose: didClose
        ))
        return try #require(NSApp.windows.first { $0.title == title })
    }

    /// Waits for the question on a window and answers it.
    private func answer(_ title: String.LocalizationValue, on window: NSWindow) async throws {
        while window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(10)) }
        func button(in view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.title == String(localized: title) { return button }
            return view.subviews.lazy.compactMap(button).first
        }
        try #require(window.attachedSheet?.contentView.flatMap(button)).performClick(nil)
        while window.attachedSheet != nil { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func `Quitting asks nothing when nothing would be lost`() async throws {
        let work = Work()
        work.isChanged = false
        let window = try open(work)
        #expect(!windows.haveChanges)
        #expect(await windows.askBeforeQuitting())
        #expect(window.isVisible)
        window.close()
    }

    @Test func `Quitting asks about each window and does what was answered`() async throws {
        let (kept, discarded) = (Work(), Work())
        let (first, second) = try (open(kept), open(discarded))
        let quitting = Task { await windows.askBeforeQuitting() }
        async let keeping: Void = answer("Keep Changes", on: first)
        async let discarding: Void = answer("Discard", on: second)
        _ = try await (keeping, discarding)
        #expect(await quitting.value)
        #expect(kept.isStored && !discarded.isStored)
        #expect(!first.isVisible && !second.isVisible)
    }

    @Test func `After Cancel the window is still there and still asks`() async throws {
        let work = Work()
        let window = try open(work)
        let quitting = Task { await windows.askBeforeQuitting() }
        try await answer("Cancel", on: window)
        #expect(await !quitting.value)
        #expect(window.isVisible)

        window.performClose(nil)
        try await answer("Discard", on: window)
        while window.isVisible { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!work.isStored)
    }

    @Test func `What can't be stored keeps the app open`() async throws {
        let work = Work()
        work.canBeStored = false
        let window = try open(work)
        let quitting = Task { await windows.askBeforeQuitting() }
        try await answer("Keep Changes", on: window)
        #expect(await !quitting.value)
        #expect(window.isVisible)
        work.isChanged = false
        window.close()
    }

    @Test func `A window that is asking already isn't asked about twice`() async throws {
        let window = try open(Work())
        window.performClose(nil)
        while window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(10)) }
        let question = window.attachedSheet
        #expect(await !windows.askBeforeQuitting())
        #expect(window.attachedSheet === question)
        try await answer("Discard", on: window)
        while window.isVisible { try await Task.sleep(for: .milliseconds(10)) }
    }

    /// The end of the app is not the end of the introduction, which goes on at the next launch.
    @Test func `Windows that close because the app quits don't count as closed`() throws {
        let work = Work()
        work.isChanged = false
        var isClosed = false
        let window = try open(work) { isClosed = true }
        windows.prepareToQuit()
        window.close()
        #expect(!isClosed)
    }
}
