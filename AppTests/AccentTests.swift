import CoreGraphics
import Foundation
import PixelKit
import Testing
@testable import PixelShot

/// The accent is one for the whole app, so these can't run at the same time.
@MainActor @Suite(.serialized)
struct AccentTests {
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "AccentTests"))
        defaults.removePersistentDomain(forName: "AccentTests")
    }

    @Test func `The chosen accent is there the next time the app opens`() {
        #expect(Preferences(defaults: defaults).accent == .yellow)
        Preferences(defaults: defaults).accent = .teal
        #expect(Accent.current == .teal)
        Accent.current = .yellow
        #expect(Preferences(defaults: defaults).accent == .teal)
        #expect(Accent.current == .teal)
        Accent.current = .yellow
    }

    @Test func `What is measured keeps the accent of that moment`() async throws {
        defer { Accent.current = .yellow }
        Accent.current = .pink
        let model = StageModel(displays: [Screens.display()], mode: .measure)
        await model.prepare()
        for x in [150.0, 300.0] {
            model.pointerMoved(to: CGPoint(x: x, y: 80), on: 1)
            model.pointerDown(at: CGPoint(x: x, y: 80), on: 1, modifiers: [])
            model.pointerUp(modifiers: [])
            Accent.current = .green
        }
        #expect(model.layers[1]?.map(\.accent) == [.pink, .green])
    }

    @Test func `Measuring in the editor uses the accent too`() {
        defer { Accent.current = .yellow }
        Accent.current = .teal
        let display = Screens.display()
        let model = EditorModel(image: display.image, document: ShotDocument(), renderer: ShotRenderer(scale: 1))
        model.tool = .measure
        model.begin(at: CGPoint(x: 150, y: 80))
        model.end()
        #expect(model.document.layers.map(\.accent) == [.teal])
    }
}
