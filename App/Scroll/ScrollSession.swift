import CoreGraphics
import Observation
import PixelKit

/// A scrolling capture in progress. The user scrolls and this keeps joining what appears.
@Observable
final class ScrollSession {
    enum Status {
        case waiting, capturing, lost, ambiguous, full, failed

        var isWarning: Bool { self != .waiting && self != .capturing }
    }

    private(set) var status = Status.waiting
    private(set) var height: Int
    private(set) var preview: CGImage?
    /// Whether what appears last goes over the rest, as in a chat that is read from its end.
    private(set) var growsUp = false
    let width: Int

    private let worker: StitchWorker

    /// The preview shows the end that grows, that many times as tall as it is wide.
    init(region: PixelRect, previewRatio: CGFloat) {
        width = region.width
        height = region.height
        worker = StitchWorker(previewRatio: previewRatio)
    }

    var canUndo: Bool { undoCount > 0 }
    private var undoCount = 0

    func consume(_ frames: AsyncThrowingStream<CGImage, Error>) async {
        do {
            for try await frame in frames {
                await apply(worker.add(frame))
                if status == .full { return }
            }
        } catch {
            status = .failed
        }
    }

    /// Drops everything since the last time the scrolling paused.
    func undo() async { await apply(worker.undo()) }

    func finish() async -> CGImage? { await worker.image() }

    private func apply(_ update: StitchWorker.Update?) {
        guard let update else { return }
        height = update.height
        undoCount = update.undoCount
        growsUp = update.growsUp
        if let preview = update.preview { self.preview = preview }
        status = switch update.outcome {
        case .appended: .capturing
        case .unchanged: status == .waiting ? .waiting : .capturing
        case .lost: .lost
        case .ambiguous: .ambiguous
        case .full: .full
        }
    }
}

/// Compares and joins frames away from the main actor.
private actor StitchWorker {
    struct Update {
        let outcome: ScrollStitcher.Outcome
        let height: Int
        let undoCount: Int
        let growsUp: Bool
        let preview: CGImage?
    }

    private let previewRatio: CGFloat
    private var stitcher: ScrollStitcher?
    private var checkpoints: [ScrollStitcher.Checkpoint] = []
    private var lastAppend = ContinuousClock.now
    /// After an undo the screen is still further along, so nothing is added until the user goes back.
    private var waitsForReturn = false

    init(previewRatio: CGFloat) { self.previewRatio = previewRatio }

    func add(_ frame: CGImage) -> Update? {
        // In place, because a second copy of the stitcher would copy the whole page for each frame.
        guard let before = stitcher?.checkpoint, let outcome = stitcher?.add(frame) else {
            stitcher = ScrollStitcher(frame)
            return update(.unchanged, showsPreview: true)
        }
        guard case .appended = outcome else {
            if outcome == .unchanged { waitsForReturn = false }
            return update(outcome, showsPreview: false)
        }
        guard !waitsForReturn else {
            stitcher?.restore(before)
            return update(.lost, showsPreview: false)
        }
        let now = ContinuousClock.now
        if checkpoints.isEmpty || now - lastAppend > .milliseconds(600) { checkpoints.append(before) }
        lastAppend = now
        return update(outcome, showsPreview: true)
    }

    func undo() -> Update? {
        guard let previous = checkpoints.popLast() else { return nil }
        stitcher?.restore(previous)
        waitsForReturn = true
        return update(.lost, showsPreview: true)
    }

    func image() -> CGImage? { stitcher?.makeImage() }

    private func update(_ outcome: ScrollStitcher.Outcome, showsPreview: Bool) -> Update? {
        stitcher.map { stitcher in
            Update(
                outcome: outcome, height: stitcher.height, undoCount: checkpoints.count, growsUp: stitcher.growsUp,
                preview: showsPreview ? stitcher.tail(rows: Int(CGFloat(stitcher.width) * previewRatio), maxPixels: 1120) : nil
            )
        }
    }
}
