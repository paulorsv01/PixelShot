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
    let width: Int

    private let worker: StitchWorker

    /// The preview shows the end of the picture, that many times as tall as it is wide.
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
        let preview: CGImage?
    }

    private let previewRatio: CGFloat
    private var stitcher: ScrollStitcher?
    private var checkpoints: [ScrollStitcher] = []
    private var lastAppend = ContinuousClock.now
    /// After an undo the screen is still further down, so nothing is added until the user goes back.
    private var waitsForReturn = false

    init(previewRatio: CGFloat) { self.previewRatio = previewRatio }

    func add(_ frame: CGImage) -> Update? {
        guard var stitcher else {
            stitcher = ScrollStitcher(frame)
            return stitcher.map { update(.unchanged, $0, showsPreview: true) }
        }
        let before = stitcher
        let outcome = stitcher.add(frame)
        guard case .appended = outcome else {
            if outcome == .unchanged { waitsForReturn = false }
            return update(outcome, before, showsPreview: false)
        }
        guard !waitsForReturn else { return update(.lost, before, showsPreview: false) }
        let now = ContinuousClock.now
        if checkpoints.isEmpty || now - lastAppend > .milliseconds(600) { checkpoints.append(before) }
        lastAppend = now
        self.stitcher = stitcher
        return update(outcome, stitcher, showsPreview: true)
    }

    func undo() -> Update? {
        guard let previous = checkpoints.popLast() else { return nil }
        stitcher = previous
        waitsForReturn = true
        return update(.lost, previous, showsPreview: true)
    }

    func image() -> CGImage? { stitcher?.makeImage() }

    private func update(_ outcome: ScrollStitcher.Outcome, _ stitcher: ScrollStitcher, showsPreview: Bool) -> Update {
        Update(
            outcome: outcome, height: stitcher.height, undoCount: checkpoints.count,
            preview: showsPreview ? stitcher.tail(rows: Int(CGFloat(stitcher.width) * previewRatio), maxPixels: 1120) : nil
        )
    }
}
