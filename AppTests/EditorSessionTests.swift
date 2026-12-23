import CoreGraphics
import Foundation
import PixelKit
import Testing
@testable import PixelShot

@MainActor
struct EditorSessionTests {
    private func session() -> EditorSession {
        let image = Screens.display().image
        let record = ShotRecord(createdAt: .now, kind: .imported, pixelWidth: image.width, pixelHeight: image.height, scale: 1)
        return EditorSession(record: record, image: image, wallpaper: nil, actions: .init(
            copy: { _, _ in }, save: { _, _ in }, saveAs: { _, _ in }, pin: { _, _ in }, copyText: { _ in }, handOff: {}, dragFile: { _, _ in nil }, finish: {}
        ))
    }

    /// A command that got the wrong answer would go on as if the person had agreed, and one without any would hang.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func aCommandLearnsHowTheEditorWasClosed(isDone: Bool) async {
        let session = session()
        let answer = Task { await session.untilClosed() }
        await Task.yield()
        if isDone { session.didFinish() }
        session.didClose()
        #expect(await answer.value == isDone)
        #expect(await session.untilClosed() == isDone)
    }

    @Test(.timeLimit(.minutes(1))) func aCommandThatGoesAwayStopsWaiting() async {
        let session = session()
        let answer = Task { await session.untilClosed() }
        await Task.yield()
        answer.cancel()
        #expect(await answer.value == false)
    }

    /// Closing asks about changes. Asking about what is already on disk would make people wonder what they did.
    @Test func onlyWhatIsNotOnDiskCountsAsAChange() throws {
        let session = session()
        #expect(!session.hasChanges)
        try session.model.apply(JSONDecoder().decode([Annotation].self, from: Data(#"[{"type": "counter", "at": [9, 9]}]"#.utf8)))
        #expect(session.hasChanges)
        session.didSave()
        #expect(!session.hasChanges)
        session.model.undo()
        #expect(session.hasChanges)
    }
}
