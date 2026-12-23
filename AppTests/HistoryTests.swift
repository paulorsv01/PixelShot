import CoreGraphics
import Foundation
import PixelKit
import Testing
@testable import PixelShot

final class HistoryTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "HistoryTests-\(UUID().uuidString)")
    private let visible = (0 ..< 5).map { _ in UUID() }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Joining puts them in this order, so sorting them by date would turn a flow around.
    @Test func severalStayInTheOrderInWhichTheyWereChosen() {
        var selection = HistorySelection()
        selection.choose(visible[3])
        selection.toggle(visible[1], in: visible)
        selection.toggle(visible[4], in: visible)
        #expect(selection.ids == [visible[3], visible[1], visible[4]])
        #expect(selection.position(of: visible[4]) == 3)
        selection.toggle(visible[1], in: visible)
        #expect(selection.ids == [visible[3], visible[4]])
        selection.extend(to: visible[1], in: visible)
        #expect(selection.ids == [visible[3], visible[2], visible[1]])
    }

    /// The newest looks selected before any click, so people expect it to be part of what they add to.
    @Test func theFirstAdditionKeepsWhatLookedSelected() {
        var selection = HistorySelection()
        #expect(selection.current(in: visible) == visible[0])
        selection.toggle(visible[2], in: visible)
        #expect(selection.ids == [visible[0], visible[2]])
    }

    @Test func whatIsNoLongerShownIsNotSelected() {
        var selection = HistorySelection()
        selection.choose(visible[0])
        selection.toggle(visible[1], in: visible)
        selection.keep([visible[1], visible[2]])
        #expect(selection.ids == [visible[1]] && !selection.hasSeveral)
    }

    /// What was drawn is part of what people join, and most of all what hides something.
    @Test func joinedCapturesKeepWhatWasDrawnOnThem() async throws {
        let library = ShotLibrary(store: ShotStore(root: folder)) { _ in throw CancellationError() }
        let picture = Screens.image(width: 80, height: 60, boxes: [])
        let plain = try await library.add(picture, scale: 1)
        var covered = try await library.add(picture, scale: 2)
        covered.document.layers = [
            Layer(content: .redaction(CGRect(x: 0, y: 0, width: 80, height: 60)), style: .init(color: .black, isFilled: true)),
        ]
        covered = try await library.saveEdits(covered, wallpaper: nil)
        let joined = try await library.join([covered.id, plain.id], isStacked: false)
        let image = try library.store.image(joined.id)
        #expect(image.width == 80 * 2 + 32 && image.height == 60 && joined.scale == 2)
        #expect(image.color(40, 30).prefix(3).allSatisfy { $0 < 40 })
        #expect(image.color(96, 30) == [0, 0, 0, 0])
        #expect(image.color(150, 30) == [255, 255, 255, 255])
        #expect(library.records.count == 3)
    }
}
