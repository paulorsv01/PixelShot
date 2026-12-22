import AppKit
import PixelKit
import SwiftUI

/// Connects the parts: a shortcut opens the stage, the stage produces a capture, the capture goes to
/// the history, the clipboard and the corner of the screen.
final class AppModel {
    let preferences: Preferences
    let library: ShotLibrary
    let hotKeys = HotKeyCenter()
    private(set) var history: HistoryController!

    private let capturer: any ScreenCapturing
    private let exporter: ShotExporter
    private let stage = StageController()
    private let scroll: ScrollController
    private let pins = PinController()
    private var thumbnails: ThumbnailController!
    private let windows = CaptureWindows()
    private var server: CaptureServer?
    /// Keeps a second shortcut from freezing the screen while the first one is still doing it.
    private var isFreezing = false

    private static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.paulorsv01.PixelShot"

    init(
        preferences: Preferences = Preferences(), capturer: any ScreenCapturing = ScreenCapturer(),
        store: ShotStore = ShotStore(root: AppFolder.history(bundleIdentifier: AppModel.bundleIdentifier))
    ) {
        self.preferences = preferences
        self.capturer = capturer
        library = ShotLibrary(store: store)
        exporter = ShotExporter(preferences: preferences)
        scroll = ScrollController(capturer: capturer)
        thumbnails = ThumbnailController(preferences: preferences, actions: ThumbnailActions(
            copy: { [unowned self] id in copy(id) { self.thumbnails.stack.remove(id) } },
            save: { [unowned self] id in save(id) { self.thumbnails.stack.remove(id) } },
            edit: { [unowned self] id in edit(id) },
            pin: { [unowned self] id in pin(id) { self.thumbnails.stack.remove(id) } },
            dragFile: { [unowned self] id in dragFile(id) }
        ))
        history = HistoryController(library: library, actions: HistoryActions(
            edit: { [unowned self] id in edit(id) },
            copy: { [unowned self] id in copy(id) { self.history.close() } },
            save: { [unowned self] id in save(id) { self.history.close() } },
            pin: { [unowned self] id in pin(id) { self.history.close() } },
            dragFile: { [unowned self] id in dragFile(id) }
        ))
    }

    func start() {
        exporter.removeDragFiles()
        hotKeys.onAction = { [weak self] in self?.perform($0) }
        hotKeys.register(preferences.shortcuts)
        Task {
            await library.load()
            await library.prune(preferences.retention)
        }
        if !capturer.isAuthorized { capturer.requestAccess() }
        let server = CaptureServer(url: CaptureRequest.socketURL(bundleIdentifier: Self.bundleIdentifier)) { [unowned self] in
            await respond(to: $0)
        }
        self.server = server
        do { try server.start() } catch { present(error) }
    }

    func stop() { server?.stop() }

    func perform(_ action: GlobalAction) {
        if scroll.isRunning {
            if action == .openStage { scroll.finish() }
            return
        }
        if let model = stage.model {
            switch action {
            case .openStage: model.select(.area)
            case .measure: model.select(.measure)
            case .captureScreen: model.captureDisplay()
            case .history: stage.cancel()
            }
            return
        }
        switch action {
        case .openStage: capture(.area)
        case .measure: capture(.measure)
        case .captureScreen: captureScreen()
        case .history: history.toggle()
        }
    }

    // MARK: - Capturing

    func capture(_ mode: StageModel.Mode) {
        freeze { displays in
            let outcome = await self.stage.run(displays, mode: mode)
            _ = try await self.handle(outcome)
        }
    }

    private func captureScreen() {
        freeze { displays in
            let mouse = NSEvent.mouseLocation
            guard let display = displays.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? displays.first else { return }
            _ = try await self.keep(display.image, from: display, kind: .display, window: display.windows.first)
        }
    }

    private func freeze(then work: @escaping ([FrozenDisplay]) async throws -> Void) {
        guard !isFreezing, !stage.isOpen, !scroll.isRunning else { return }
        guard capturer.isAuthorized else { return explainPermission() }
        isFreezing = true
        Task {
            do {
                let displays = try await capturer.freeze(excluding: thumbnails.windowIDs)
                isFreezing = false
                try await work(displays)
            } catch {
                isFreezing = false
                present(error)
            }
        }
    }

    /// Returns the identifier in the history, or nil when nothing was kept there.
    private func handle(_ outcome: StageModel.Outcome) async throws -> UUID? {
        switch outcome {
        case .cancelled: return nil
        case let .area(display, rect, layers, ruler, isPrivate):
            guard let image = display.image.cropping(to: rect.cgRect) else { return nil }
            let center = PixelPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
            return try await keep(
                image, from: display, kind: rect == display.bounds ? .display : .area,
                window: display.windows.first { $0.frame.contains(center) },
                document: ShotDocument(layers: layers, ruler: ruler), isPrivate: isPrivate
            )
        case let .window(display, window, layers, ruler, isPrivate):
            // The frozen picture is the fallback for a window that closed in the meantime.
            let alone = try? await capturer.captureWindow(window.id, scale: display.scale)
            guard let image = alone ?? display.image.cropping(to: window.frame.cgRect) else { return nil }
            return try await keep(
                image, from: display, kind: alone == nil ? .area : .window, window: window,
                document: ShotDocument(layers: layers, ruler: ruler), isPrivate: isPrivate
            )
        case let .scroll(display, region):
            let center = PixelPoint(x: region.x + region.width / 2, y: region.y + region.height / 2)
            guard let image = await scroll.run(region, on: display, excluding: thumbnails.windowIDs) else { return nil }
            return try await keep(image, from: display, kind: .scroll, window: display.windows.first { $0.frame.contains(center) })
        }
    }

    private func keep(
        _ image: CGImage, from display: FrozenDisplay, kind: ShotRecord.Kind, window: FrozenWindow?,
        document: ShotDocument = ShotDocument(), isPrivate: Bool = false
    ) async throws -> UUID? {
        let record = ShotRecord(
            createdAt: .now, kind: kind, appName: window?.appName, bundleIdentifier: window?.bundleIdentifier,
            windowTitle: window?.title, pixelWidth: image.width, pixelHeight: image.height, scale: display.scale,
            document: document
        )
        let finished = document.layers.isEmpty ? image : record.renderer.render(image, document: document) ?? image
        if isPrivate || preferences.copiesAutomatically { try exporter.copy(finished, scale: record.scale) }
        guard !isPrivate else { return nil }
        try await library.add(record, image: image)
        let screen = NSScreen.screens.first { $0.displayID == display.id }
        if let thumbnail = await library.thumbnail(record.id) { thumbnails.show(record.id, image: thumbnail, on: screen) }
        await library.prune(preferences.retention)
        return record.id
    }

    // MARK: - Commands

    private func respond(to request: CaptureRequest) async -> CaptureResponse {
        guard capturer.isAuthorized else {
            return .failed(message: "PixelShot is not allowed to see the screen. Turn it on in System Settings, Privacy & Security, Screen & System Audio Recording.")
        }
        guard !isFreezing, !stage.isOpen, !scroll.isRunning else {
            return .failed(message: "PixelShot is busy with another capture.")
        }
        do {
            isFreezing = true
            defer { isFreezing = false }
            let displays = try await capturer.freeze(excluding: thumbnails.windowIDs)
            isFreezing = false
            let proposal = try Self.proposal(for: request.target, in: displays)
            if let window = proposal?.window, let app = window.bundleIdentifier, preferences.unattendedApps.contains(app),
               let display = displays.first(where: { $0.id == proposal?.displayID }) {
                let image = try await capturer.captureWindow(window.id, scale: display.scale)
                return try await keep(image, from: display, kind: .window, window: window).map(CaptureResponse.captured) ?? .cancelled
            }
            let outcome = await stage.run(
                displays, mode: proposal?.window == nil ? .area : .window, request: StageModel.Request(proposal: proposal)
            )
            return try await handle(outcome).map(CaptureResponse.captured) ?? .cancelled
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    private static func proposal(
        for target: CaptureRequest.Target, in displays: [FrozenDisplay]
    ) throws -> StageModel.Request.Proposal? {
        func display(_ id: UInt32?) throws -> FrozenDisplay {
            guard let display = id == nil ? displays.first : displays.first(where: { $0.id == id }) else {
                throw CaptureError.displayUnavailable
            }
            return display
        }
        switch target {
        case .interactive:
            return nil
        case let .display(id):
            let display = try display(id)
            return .init(displayID: display.id, rect: display.bounds)
        case let .area(rect, id):
            let display = try display(id)
            guard let visible = rect.intersection(display.bounds) else { throw CaptureError.areaOutsideDisplay }
            return .init(displayID: display.id, rect: visible)
        case let .window(bundleIdentifier, number):
            for display in displays {
                let window = display.windows.first {
                    number == nil ? $0.bundleIdentifier == bundleIdentifier : $0.id == number
                }
                if let window { return .init(displayID: display.id, rect: window.frame, window: window) }
            }
            throw CaptureError.windowUnavailable
        }
    }

    // MARK: - Using a capture

    private func copy(_ id: UUID, then finish: @escaping () -> Void) {
        withImage(id) { record, image in
            try self.exporter.copy(image, scale: record.scale)
            finish()
        }
    }

    private func save(_ id: UUID, then finish: @escaping () -> Void) {
        withImage(id) { record, image in
            try self.exporter.save(image, of: record)
            finish()
        }
    }

    private func pin(_ id: UUID, then finish: @escaping () -> Void) {
        withImage(id) { record, image in
            self.pins.pin(image, scale: record.scale, on: NSScreen.main)
            finish()
        }
    }

    private func dragFile(_ id: UUID) -> URL? {
        guard let record = library.record(id), let image = try? library.store.render(record) else { return nil }
        return try? exporter.dragFile(image, of: record)
    }

    private func withImage(_ id: UUID, _ work: @escaping (ShotRecord, CGImage) throws -> Void) {
        guard let record = library.record(id) else { return }
        attempt { try work(record, await self.library.rendered(record)) }
    }

    // MARK: - Editing

    private func edit(_ id: UUID) {
        thumbnails.stack.remove(id)
        guard let record = library.record(id), !windows.focus(id) else { return }
        guard !record.isRecording else { return trim(record) }
        attempt {
            let image = try self.library.store.image(id)
            let session = EditorSession(
                record: record, image: image, wallpaper: self.library.store.wallpaper(id), actions: self.editorActions(id)
            )
            self.windows.open(CaptureWindows.Content(
                id: id, title: record.title,
                size: CaptureWindows.size(
                    for: CGSize(width: record.pixelWidth, height: record.pixelHeight), scale: record.scale,
                    controls: CGSize(width: 290, height: 170), minimum: EditorView.minSize
                ),
                view: AnyView(EditorView(session: session)), hasChanges: { session.model.canUndo },
                warning: String(localized: "Redacted areas are removed from the original for good."),
                commit: { await self.finishEditing(session) }
            ))
            if session.wallpaper == nil, let screen = NSScreen.main {
                session.wallpaper = await self.capturer.wallpaper(for: screen.displayID)
            }
        }
    }

    private func trim(_ record: ShotRecord) {
        let session = TrimSession(
            record: record, movie: library.store.originalMovieURL(record.id), preferences: preferences,
            actions: TrimSession.Actions(
                copy: { try self.exporter.copy($0, of: record) },
                save: { try self.exporter.save($0, of: record) },
                keep: { try await self.keepTrim($0, of: record, movie: $1, firstFrame: $2) },
                finish: { self.windows.finish(record.id) }
            )
        )
        windows.open(CaptureWindows.Content(
            id: record.id, title: record.title,
            size: CaptureWindows.size(
                for: CGSize(width: record.pixelWidth, height: record.pixelHeight), scale: record.scale,
                controls: CGSize(width: 0, height: 200), minimum: TrimView.minSize
            ),
            view: AnyView(TrimView(session: session)), hasChanges: { session.hasChanges },
            warning: String(localized: "The original recording stays as it is."),
            commit: {
                do {
                    try await session.commit()
                    return true
                } catch is CancellationError {
                    return false
                } catch {
                    self.present(error)
                    return false
                }
            },
            didClose: { session.close() }
        ))
    }

    private func keepTrim(
        _ trim: ClosedRange<TimeInterval>?, of recording: ShotRecord, movie: URL?, firstFrame: CGImage
    ) async throws {
        var record = library.record(recording.id) ?? recording
        record.trim = trim
        try await library.saveTrim(record, movie: movie, firstFrame: firstFrame)
        exporter.removeDragFiles(of: record.id)
        if preferences.copiesAutomatically { try exporter.copy(library.store.movieURL(record), of: record) }
    }

    private func editorActions(_ id: UUID) -> EditorSession.Actions {
        EditorSession.Actions(
            copy: { image, record in self.attempt { try self.exporter.copy(image, scale: record.scale) } },
            save: { image, record in self.attempt { try self.exporter.save(image, of: record) } },
            pin: { image, record in self.pins.pin(image, scale: record.scale, on: NSScreen.main) },
            dragFile: { image, record in try? self.exporter.dragFile(image, of: record) },
            finish: { self.windows.finish(id) }
        )
    }

    private func finishEditing(_ session: EditorSession) async -> Bool {
        // Copying again replaces the version from before the edit, which may show what is now redacted.
        guard let image = session.rendered() else { return false }
        guard session.model.document != session.record.document else { return true }
        var record = library.record(session.record.id) ?? session.record
        record.document = session.model.document
        do {
            try await library.saveEdits(record, wallpaper: session.wallpaper)
            exporter.removeDragFiles(of: record.id)
            if preferences.copiesAutomatically { try exporter.copy(image, scale: record.scale) }
            return true
        } catch {
            present(error)
            return false
        }
    }

    // MARK: - Problems

    private func attempt(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { present(error) }
        }
    }

    private func present(_ error: Error) {
        NSApp.activate()
        NSApp.presentError(error)
    }

    private func explainPermission() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "PixelShot needs to see the screen")
        alert.informativeText = String(localized: "Turn on PixelShot in Screen & System Audio Recording, then open the app again. Nothing leaves this Mac.")
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        capturer.requestAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
}
