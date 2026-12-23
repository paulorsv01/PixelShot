import AppKit
import Observation

/// Whoever talks, already on the frozen screen and in the place where the recording will show them. The camera turns on once
/// there is something to record, and the recording goes on with the same one.
final class StageCamera {
    /// Makes one that is still off, over an area of the screen.
    typealias Make = (_ id: String, _ area: CGRect) throws -> CameraBubble

    private let model: StageModel
    private let preferences: Preferences
    private let make: Make
    private let view: (CGDirectDisplayID) -> StageView?
    private var id: String?
    private var bubble: CameraBubble?
    private var opening: Task<CameraBubble, any Error>?
    private var isFollowing = true

    init(model: StageModel, preferences: Preferences, make: @escaping Make, view: @escaping (CGDirectDisplayID) -> StageView?) {
        self.model = model
        self.preferences = preferences
        self.make = make
        self.view = view
        follow()
    }

    /// The camera of the recording that starts. Nil when there is none, or when it couldn't be turned on.
    func take() async -> CameraBubble? {
        isFollowing = false
        let bubble = try? await opening?.value
        self.bubble = nil
        opening = nil
        guard let bubble, bubble.isConnected else {
            bubble?.close()
            return nil
        }
        bubble.leaveStage()
        return bubble
    }

    /// The stage goes away and the camera stays on, for `take()`.
    func leaveStage() {
        isFollowing = false
        bubble?.leaveStage()
    }

    func close() {
        isFollowing = false
        turnOff()
    }

    private func follow() {
        guard isFollowing else { return }
        withObservationTracking(update) { [weak self] in
            // Fires before the new value is stored.
            Task { @MainActor in self?.follow() }
        }
    }

    private func update() {
        let wanted = model.canRecord ? preferences.recording.cameraID : nil
        if wanted != id {
            turnOff()
            if let wanted { turnOn(wanted) }
        }
        place()
    }

    private func turnOn(_ id: String) {
        guard let area else { return }
        self.id = id
        let opening = Task {
            let bubble = try make(id, area)
            do { try await bubble.start() } catch {
                bubble.close()
                throw error
            }
            return bubble
        }
        self.opening = opening
        Task {
            // Without a picture there is nothing to show. Recording tries again and says what is wrong.
            guard let bubble = try? await opening.value, self.opening == opening else { return }
            self.bubble = bubble
            place()
        }
    }

    private func turnOff() {
        id = nil
        bubble?.close()
        // It may still be on its way.
        if bubble == nil, let opening { Task { try? await opening.value.close() } }
        bubble = nil
        opening = nil
    }

    private var area: CGRect? {
        guard let display = model.active, let target = model.recordingTarget else { return nil }
        return switch target {
        case let .area(rect): display.screenRect(rect)
        case let .window(window): display.screenRect(window.frame)
        }
    }

    private func place() {
        // Read even without a bubble, so that it is told about changes.
        let area = area, isChoosing = model.drag != nil
        guard isFollowing, let bubble else { return }
        guard let area, let display = model.active, let view = view(display.id), !isChoosing else { return bubble.hideOnStage() }
        bubble.area = area
        view.show(bubble)
    }
}
