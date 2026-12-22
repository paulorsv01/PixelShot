import AppKit
import SwiftUI
import Testing
@testable import PixelShot

@MainActor struct IntroductionTests {
    private final class Mac {
        var canSeeScreen = false
        var taken: Set<Shortcut> = []
        var registered: [GlobalAction: Shortcut]?
        var isShowingTheWay = false
    }

    private let mac = Mac()
    private let suite = UUID().uuidString

    private func preferences() -> Preferences { Preferences(defaults: UserDefaults(suiteName: suite)!) }

    private func introduction(_ preferences: Preferences) -> Introduction {
        Introduction(preferences: preferences, system: .init(
            canSeeScreen: { [mac] in mac.canSeeScreen }, askToSeeScreen: { [mac] in mac.isShowingTheWay = true },
            stopAsking: { [mac] in mac.isShowingTheWay = false }, isTaken: { [mac] in mac.taken.contains($0) },
            use: { [mac] in mac.registered = $0 }, perform: { _ in }
        ))
    }

    private func show(_ introduction: Introduction) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: IntroductionView.size), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: IntroductionView(introduction: introduction))
        window.orderBack(nil)
        return window
    }

    private func advance(_ introduction: Introduction, to step: Introduction.Step) {
        while introduction.step != step {
            if introduction.step == .shortcuts { introduction.choose(.separate) }
            introduction.next()
        }
    }

    /// The app would take ⇧⌘4 from macOS or from another app without asking.
    @Test func `No shortcut is taken before one is chosen`() {
        let introduction = introduction(preferences())
        #expect(preferences().shortcuts.isEmpty)
        introduction.next()
        introduction.next()
        #expect(introduction.step == .shortcuts)
        introduction.next()
        #expect(introduction.step == .shortcuts)
        #expect(mac.registered == nil)

        introduction.choose(.macOS)
        #expect(mac.registered == ShortcutSet.macOS.shortcuts)
        #expect(preferences().shortcuts == ShortcutSet.macOS.shortcuts)
    }

    @Test func `Going without shortcuts is a choice too`() {
        let introduction = introduction(preferences())
        advance(introduction, to: .shortcuts)
        #expect(introduction.choice == nil)
        introduction.choose(.none)
        introduction.next()
        #expect(introduction.step == .practice)
        #expect(preferences().shortcuts.isEmpty)
    }

    @Test func `What macOS lets go of is checked off`() throws {
        mac.taken = try [#require(ShortcutSet.macOS.shortcuts[.openStage]), #require(ShortcutSet.macOS.shortcuts[.record])]
        let introduction = introduction(preferences())
        introduction.choose(.macOS)
        #expect(introduction.taken == [.openStage, .record])
        mac.taken = []
        introduction.refresh()
        #expect(introduction.taken.isEmpty)
    }

    /// macOS closes the app to give it the permission, in the middle of the introduction.
    @Test func `It goes on where it was when the app opens again`() {
        let first = introduction(preferences())
        first.next()
        #expect(!first.canSeeScreen)
        mac.canSeeScreen = true
        let second = introduction(preferences())
        #expect(second.step == .permission)
        #expect(second.canSeeScreen)
    }

    /// The window goes away with the app that macOS closes, and the introduction was taken as over.
    @Test func `Quitting doesn't count as closing the window`() throws {
        let windows = CaptureWindows()
        var closed = 0
        for _ in 0 ..< 2 {
            let title = UUID().uuidString
            windows.open(.init(id: UUID(), title: title, size: CGSize(width: 200, height: 200), view: AnyView(EmptyView()), didClose: { closed += 1 }))
            let window = try #require(NSApp.windows.first { $0.title == title })
            if closed == 1 { windows.prepareToQuit() }
            window.close()
        }
        #expect(closed == 1)
    }

    /// People were left on a page with nothing more to do in it.
    @Test func `It goes on by itself once the permission is there`() async throws {
        let introduction = introduction(preferences())
        introduction.next()
        let window = show(introduction)
        defer { window.close() }
        mac.canSeeScreen = true
        for _ in 0 ..< 60 where introduction.step == .permission { try await Task.sleep(for: .milliseconds(100)) }
        #expect(introduction.step == .shortcuts)
    }

    @Test func `The permission is left out when it was given before`() {
        mac.canSeeScreen = true
        let introduction = introduction(preferences())
        introduction.next()
        #expect(introduction.step == .shortcuts)
        introduction.back()
        #expect(introduction.step == .welcome)
    }

    /// The guide would stay over System Settings after the user gave up on it.
    @Test func `Going on without the permission puts the guide away`() {
        let introduction = introduction(preferences())
        advance(introduction, to: .permission)
        introduction.askToSeeScreen()
        #expect(mac.isShowingTheWay)
        introduction.next()
        #expect(!mac.isShowingTheWay)
        introduction.back()
        introduction.askToSeeScreen()
        introduction.end()
        #expect(!mac.isShowingTheWay)
    }

    @Test func `Closing it ends it for good`() {
        let introduction = introduction(preferences())
        #expect(preferences().introductionStep != nil)
        introduction.end()
        #expect(preferences().introductionStep == nil)
    }

    /// Controls that come and go in a window on the screen can hang SwiftUI, and the whole app with it.
    @Test func `Every step can be walked through on the screen`() async throws {
        let introduction = introduction(preferences())
        let window = show(introduction)
        defer { window.close() }
        for _ in 0 ..< 3 {
            for set in ShortcutSet.allCases {
                introduction.choose(set)
                advance(introduction, to: .finish)
                while introduction.step != .welcome {
                    introduction.back()
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
        }
        #expect(introduction.step == .welcome)
    }
}
