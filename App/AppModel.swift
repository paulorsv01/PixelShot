import AppKit
import PixelKit
import SwiftUI
import UniformTypeIdentifiers

/// Connects the parts: a shortcut opens the stage, the stage produces a capture, the capture goes to
/// the history, the clipboard and the corner of the screen.
final class AppModel {
    let preferences: Preferences
    let library: ShotLibrary
    let hotKeys = HotKeyCenter()
    let updater = Updater()
    private(set) var history: HistoryController!
    private var introduction: Introduction?
    private let screenAccess: ScreenAccessGuide

    private let capturer: any ScreenCapturing
    private let exporter: ShotExporter
    private let stage: StageController
    private let scroll: ScrollController
    private let countdown = CountdownController()
    private(set) var recorder: RecordingController!
    let pins = PinController()
    private let notices = NoticeController()
    private var thumbnails: ThumbnailController!
    private let windows = CaptureWindows()
    private var editors: [UUID: EditorSession] = [:]
    private var server: CaptureServer?
    /// Keeps a second shortcut from freezing the screen while the first one is still doing it.
    private var isFreezing = false
    /// The capture in progress, from the frozen screen to the history.
    private var work: Task<Void, Never>?
    private var loading: Task<Void, Never>?

    private static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.pixelshot.app"

    init(
        preferences: Preferences = Preferences(), capturer: any ScreenCapturing = ScreenCapturer(),
        store: ShotStore = ShotStore(root: AppFolder.history(bundleIdentifier: AppModel.bundleIdentifier)),
        pasteboard: NSPasteboard = .general
    ) {
        self.preferences = preferences
        self.capturer = capturer
        screenAccess = ScreenAccessGuide { capturer.isAuthorized }
        library = ShotLibrary(store: store)
        exporter = ShotExporter(preferences: preferences, pasteboard: pasteboard)
        stage = StageController(preferences: preferences, copy: exporter.copy) { [preferences, notices] id, area in
            let camera = try CameraBubble(CameraSession(id: id), look: preferences.cameraLook, over: area)
            camera.onChange = { preferences.cameraLook = $0 }
            camera.onLoss = { notices.show("The camera is gone", symbol: "video.slash") }
            return camera
        }
        scroll = ScrollController(capturer: capturer)
        thumbnails = ThumbnailController(preferences: preferences, actions: ThumbnailActions(
            copy: { [unowned self] id in copy(id) { self.thumbnails.stack.remove(id) } },
            save: { [unowned self] id in save(id) { self.thumbnails.stack.remove(id) } },
            edit: { [unowned self] id in edit(id) },
            pin: { [unowned self] id in pin(id) { self.thumbnails.stack.remove(id) } },
            copyText: { [unowned self] id in copyText(id) },
            handOff: { [unowned self] id in handOff(id) },
            compare: { [unowned self] id in compare(id) },
            dragFile: { [unowned self] id in dragFile(id) }
        ))
        history = HistoryController(library: library, actions: HistoryActions(
            edit: { [unowned self] id in edit(id) },
            copy: { [unowned self] id in copy(id) { self.history.close() } },
            save: { [unowned self] id in save(id) { self.history.close() } },
            saveAs: { [unowned self] id in saveAs(id) },
            pin: { [unowned self] id in pin(id) { self.history.close() } },
            copyText: { [unowned self] id in
                history.close()
                copyText(id)
            },
            handOff: { [unowned self] id in
                history.close()
                handOff(id)
            },
            compare: { [unowned self] id in compare(id) },
            join: { [unowned self] ids, isStacked in join(ids, isStacked: isStacked) },
            dragFile: { [unowned self] id in dragFile(id) }
        ))
        recorder = RecordingController { [unowned self] in present($0) }
    }

    func start() {
        exporter.removeDragFiles()
        hotKeys.onAction = { [weak self] in self?.perform($0) }
        hotKeys.register(preferences.shortcuts)
        let loading = Task { await library.load() }
        self.loading = loading
        Task {
            await loading.value
            await library.prune(preferences.retention)
            stage.warmUp()
            readTexts()
        }
        // The introduction asks for everything in its own time, whether to look for updates included.
        if preferences.introductionStep == nil { updater?.start() } else { showIntroduction() }
        answerCommands()
    }

    /// Opens or closes the socket of the command line, as the settings say.
    func answerCommands() {
        server?.stop()
        server = nil
        guard preferences.answersCommands else { return }
        let server = CaptureServer(url: HostRequest.socketURL(bundleIdentifier: Self.bundleIdentifier)) { [unowned self] in
            await respond(to: $0)
        }
        self.server = server
        do { try server.start() } catch { present(error) }
    }

    /// In the background and behind everything else. The very first reading takes macOS over a minute, so it is better done now
    /// than when somebody wants to copy a word. After that the reader would only take memory while nobody needs it.
    func readTexts() {
        if !preferences.readsText { library.removeTexts() }
        Task(priority: .utility) {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let versions = "\(ProcessInfo.processInfo.operatingSystemVersionString), \(version)"
            if preferences.preparedReader != versions {
                await TextReader.prepare()
                preferences.preparedReader = versions
            }
            if preferences.readsText { await library.readTexts() }
        }
    }

    /// Whether quitting now would lose something.
    var hasUnfinishedWork: Bool { windows.haveChanges || recorder.isRunning }

    /// Returns false when the app has to stay open.
    func finishBeforeQuitting() async -> Bool {
        guard await windows.askBeforeQuitting() else { return false }
        if recorder.isRunning { await finishRecording() }
        return true
    }

    func prepareToQuit() { windows.prepareToQuit() }

    func stop() { server?.stop() }

    /// Opening the app again while it runs brings up what was left open, or the history.
    func reopen() { preferences.introductionStep == nil ? history.toggle() : showIntroduction() }

    // MARK: - Introduction

    private static let introductionID = UUID()

    func showIntroduction() {
        guard !windows.focus(Self.introductionID) else { return }
        let introduction = Introduction(preferences: preferences, updater: updater, system: .init(
            canSeeScreen: { [capturer] in capturer.isAuthorized },
            askToSeeScreen: { [screenAccess] in screenAccess.show(from: NSApp.keyWindow?.frame) },
            stopAsking: { [screenAccess] in screenAccess.close() },
            use: { [hotKeys] in hotKeys.register($0) },
            perform: { [unowned self] in perform($0) }
        ))
        introduction.onFinish = { [unowned self] in windows.finish(Self.introductionID) }
        self.introduction = introduction
        windows.open(.init(
            id: Self.introductionID, title: String(localized: "Welcome to PixelShot"), isImmersive: true,
            size: IntroductionView.size, view: AnyView(IntroductionView(introduction: introduction)),
            didClose: { [unowned self] in
                introduction.end()
                self.introduction = nil
            }
        ))
    }

    /// Finishes the file of a recording in progress.
    private func finishRecording() async {
        recorder.stop()
        await work?.value
    }

    func perform(_ action: GlobalAction) {
        if scroll.isRunning || countdown.isRunning || recorder.isRunning {
            if action == .openStage || action == .record { finishLive() }
            if action == .measure { recorder.toggleDrawing() }
            return
        }
        if let model = stage.model {
            switch action {
            case .openStage:
                model.select(.photo)
                model.select(.area)
            case .record: model.select(.video)
            case .measure: model.select(.measure)
            case .captureScreen: model.captureDisplay()
            case .history: stage.cancel()
            }
            return
        }
        switch action {
        case .openStage: capture(.area)
        case .record: capture(.area, medium: .video)
        case .measure: capture(.measure)
        case .captureScreen: captureScreen()
        case .history:
            history.toggle()
            introduction?.complete(.history)
        }
    }

    func showHistory() {
        if !history.isOpen { perform(.history) }
    }

    /// Ends whatever goes on over the live screen.
    private func finishLive() {
        scroll.finish()
        countdown.cancel()
        recorder.stop()
    }

    // MARK: - Capturing

    /// What the app itself puts over the screen, which has no place in a capture.
    private var ownWindowIDs: [CGWindowID] { thumbnails.windowIDs + notices.windowIDs }
    private var hiddenWindowIDs: [CGWindowID] { ownWindowIDs + preferences.hiddenClutter.windowIDs }

    private var isBusy: Bool {
        isFreezing || stage.isOpen || scroll.isRunning || countdown.isRunning || recorder.isRunning
    }

    func capture(_ mode: StageModel.Mode, medium: StageModel.Medium = .photo) {
        freeze { displays in
            let outcome = await self.stage.run(displays, mode: mode, medium: medium)
            if self.stage.hasMeasured { self.introduction?.complete(.measure) }
            let isDelayed = self.preferences.delay > 0
            _ = try await self.handle(self.afterDelay(outcome), showsPointer: isDelayed && self.preferences.showsPointer)
        }
    }

    private func captureScreen() {
        freeze(showsPointer: preferences.showsPointer) { displays in
            let mouse = NSEvent.mouseLocation
            guard let display = displays.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? displays.first else { return }
            _ = try await self.keep(display.image, from: display, kind: .display, window: display.windows.first)
        }
    }

    private func freeze(showsPointer: Bool = false, then work: @escaping ([FrozenDisplay]) async throws -> Void) {
        guard !isBusy else { return }
        guard capturer.isAuthorized else { return explainPermission() }
        isFreezing = true
        self.work = Task {
            do {
                let displays = try await capturer.freeze(excluding: hiddenWindowIDs, showsPointer: showsPointer)
                isFreezing = false
                try await work(displays)
            } catch {
                isFreezing = false
                present(error)
            }
        }
    }

    /// Repeats the choice on a new picture once the time the user asked for is over. What was measured belongs to
    /// the old picture and stays behind.
    private func afterDelay(_ outcome: StageModel.Outcome) async throws -> StageModel.Outcome {
        guard preferences.delay > 0 else { return outcome }
        switch outcome {
        case .cancelled, .scroll, .text, .record: return outcome
        case let .area(old, rect, _, ruler, isPrivate):
            guard let display = try await frozenAgain(old, choice: old.screenRect(rect)) else { return .cancelled }
            return .area(display, rect, layers: [], ruler: ruler, isPrivate: isPrivate)
        case let .window(old, window, _, ruler, isPrivate):
            let area = old.screenRect(window.frame)
            guard let display = try await frozenAgain(old, choice: area) else { return .cancelled }
            let moved = display.windows.first { $0.id == window.id }
            guard let moved else { throw CaptureError.windowUnavailable }
            return .window(display, moved, layers: [], ruler: ruler, isPrivate: isPrivate)
        }
    }

    private func frozenAgain(_ display: FrozenDisplay, choice: CGRect) async throws -> FrozenDisplay? {
        guard await countDown(.photo, under: choice, on: display) else { return nil }
        let displays = try await capturer.freeze(
            excluding: hiddenWindowIDs + countdown.windowIDs, showsPointer: preferences.showsPointer
        )
        guard let live = displays.first(where: { $0.id == display.id }) else { throw CaptureError.displayUnavailable }
        return live
    }

    private func countDown(_ purpose: CountdownController.Purpose, under area: CGRect, on display: FrozenDisplay) async -> Bool {
        guard preferences.delay > 0 else { return true }
        hotKeys.onStop = { [weak self] in self?.countdown.cancel() }
        defer { hotKeys.onStop = nil }
        // The whole display has nothing under it, and its control belongs above the Dock.
        let anchor = area.contains(display.visibleFrame) ? display.visibleFrame : area
        return await countdown.run(preferences.delay, for: purpose, under: anchor, in: display.visibleFrame)
    }

    /// Returns the identifier in the history, or nil when nothing was kept there.
    private func handle(_ outcome: StageModel.Outcome, showsPointer: Bool = false) async throws -> UUID? {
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
            let alone = try? await capturer.captureWindow(window.id, scale: display.scale, showsPointer: showsPointer)
            guard let image = alone ?? display.image.cropping(to: window.frame.cgRect) else { return nil }
            return try await keep(
                image, from: display, kind: alone == nil ? .area : .window, window: window,
                document: ShotDocument(layers: layers, ruler: ruler), isPrivate: isPrivate
            )
        case let .scroll(display, region):
            let center = PixelPoint(x: region.x + region.width / 2, y: region.y + region.height / 2)
            guard let image = await scroll.run(region, on: display, excluding: ownWindowIDs) else { return nil }
            return try await keep(image, from: display, kind: .scroll, window: display.windows.first { $0.frame.contains(center) })
        case let .text(display, area):
            guard let image = display.image.cropping(to: area.cgRect) else { return nil }
            try await copyText(on: NSScreen.screens.first { $0.displayID == display.id }) { try await TextReader().read(image) }
            return nil
        case let .record(display, target, layers, ruler, isPrivate):
            let drawing = drawing(over: target, on: display, document: ShotDocument(layers: layers, ruler: ruler))
            defer { drawing?.close() }
            return try await record(target, on: display, drawing: drawing, isPrivate: isPrivate)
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
        let finished = try await Self.png(image, of: record)
        if isPrivate || preferences.copiesAutomatically { try await exporter.copy(.png(finished), scale: record.scale) }
        guard !isPrivate else { return nil }
        try await library.add(record, image: image, png: document.changesPicture ? nil : finished)
        introduction?.complete(.capture)
        if preferences.savesAutomatically { try await exporter.save(.png(finished), of: record) }
        await showInCorner(record, of: display)
        return record.id
    }

    /// Once for the clipboard, the history and the folder, and away from the main actor, because it takes up to half a second
    /// on a large display.
    @concurrent private static func png(_ image: CGImage, of record: ShotRecord) async throws -> Data {
        try ImageFile.png(record.renderer.render(image, document: record.document) ?? image, scale: record.scale)
    }

    private func showInCorner(_ record: ShotRecord, of display: FrozenDisplay) async {
        let screen = NSScreen.screens.first { $0.displayID == display.id }
        if let thumbnail = await library.thumbnail(record.id) { thumbnails.show(record, image: thumbnail, on: screen) }
        await library.prune(preferences.retention)
        await capturer.prepare(toExclude: hiddenWindowIDs)
        readNewTexts()
    }

    // MARK: - Recording

    /// Starts with what was measured before, which stays where it is from the frozen screen on.
    private func drawing(over target: RecordingTarget, on display: FrozenDisplay, document: ShotDocument) -> ScreenDrawing? {
        let rect = target.frame
        var source = ScreenDrawing.Source(area: display.screenRect(rect)) { [capturer] in capturer.pictures(of: target, on: display) }
        if case let .window(window) = target { source.window = { LiveWindow.find(window.id) } }
        source.onFailure = { [weak self] in self?.present($0) }
        guard let image = display.picture(of: rect) else { return nil }
        let drawing = ScreenDrawing(over: image, scale: display.scale, document: document, style: preferences.annotationStyle, source: source)
        drawing.onStyle = { [preferences] in preferences.annotationStyle = $0 }
        measureLikeBefore(drawing.editor)
        return drawing
    }

    private func record(
        _ target: RecordingTarget, on display: FrozenDisplay, drawing: ScreenDrawing?, isPrivate: Bool
    ) async throws -> UUID? {
        let area: CGRect
        let window: FrozenWindow?
        switch target {
        case let .area(rect):
            area = display.screenRect(rect)
            let center = PixelPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
            window = display.windows.first { $0.frame.contains(center) }
        case let .window(chosen):
            area = display.screenRect(chosen.frame)
            window = chosen
        }
        // Whatever ends this before the recording has the camera also turns it off.
        defer { stage.closeCamera() }
        var options = preferences.recording
        if let microphone = options.microphoneID, !InputDevice.connected(.microphone).contains(where: { $0.id == microphone }) {
            throw RecordingError.microphoneUnavailable
        }
        // An option can have been on since before macOS had to be asked.
        for access in options.accesses {
            switch await access.ask(offeringToGoOn: true) {
            case .granted: break
            case .goesOnWithout: options.turnOff(access)
            case .refused, .openedSettings: return nil
            }
        }
        // Before the countdown, so that people have the time to look into it.
        let camera: CameraBubble? = if let id = options.cameraID { try await openCamera(id, over: area) } else { nil }
        guard await countDown(.video, under: area, on: display) else {
            camera?.close()
            return nil
        }
        let keys = options.shownKeys.map { KeyOverlay($0, over: area, scale: display.scale) }
        let cover = await cover(target, on: display)
        defer { cover?.close() }
        let recording: any ScreenRecording
        do {
            if case .window = target { try await camera?.record(in: cameraFolder()) }
            recording = try await capturer.record(
                target, on: display, options: options, including: [cover?.windowID, drawing?.windowID, camera?.windowID, keys?.windowID].compactMap(\.self),
                hidesNotifications: preferences.hiddenClutter.contains(.notifications)
            )
        } catch {
            camera?.close()
            keys?.close()
            throw error
        }
        hotKeys.onStop = { [weak self] in self?.recorder.stop() }
        defer { hotKeys.onStop = nil }
        // Whoever leaves the pointer out of a recording doesn't expect it to be in there some other way.
        let recorded: () -> CGRect? = if case let .window(window) = target { PointerRecorder.area(of: window.id) } else { { area } }
        let pointer = options.showsPointer ? PointerRecorder(over: recorded) : nil
        guard let movie = try await recorder.run(
            recording, target: target, on: display, options: options, keys: keys, camera: camera, pointer: pointer,
            drawing: drawing, drawingKeys: preferences.shortcuts[.measure]?.symbols
        ) else { return nil }
        return try await keep(movie, pointer: pointer?.track, from: display, window: window, isPrivate: isPrivate)
    }

    private func keep(
        _ movie: URL, pointer: PointerTrack?, from display: FrozenDisplay, window: FrozenWindow?, isPrivate: Bool
    ) async throws -> UUID? {
        do {
            let details = try await MovieFile.details(movie)
            let record = ShotRecord(
                createdAt: .now, kind: .recording, appName: window?.appName, bundleIdentifier: window?.bundleIdentifier,
                windowTitle: window?.title, pixelWidth: details.width, pixelHeight: details.height, scale: display.scale,
                duration: details.duration
            )
            if isPrivate {
                try exporter.copy(movie, of: record)
            } else {
                try await library.add(record, movie: movie, firstFrame: MovieFile.frame(movie), pointer: pointer)
                await showInCorner(record, of: display)
                let kept = library.store.movieURL(record)
                if preferences.copiesAutomatically { try exporter.copy(kept, of: record) }
                if preferences.savesAutomatically { try exporter.save(kept, of: record) }
            }
            try? FileManager.default.removeItem(at: movie.deletingLastPathComponent())
            return isPrivate ? nil : record.id
        } catch {
            // Whatever went wrong, the user can still take the movie from where it was recorded.
            if FileManager.default.fileExists(atPath: movie.path(percentEncoded: false)) {
                NSWorkspace.shared.activateFileViewerSelecting([movie])
            }
            throw error
        }
    }

    private func cover(_ target: RecordingTarget, on display: FrozenDisplay) async -> DesktopCover? {
        guard case .area = target, preferences.hiddenClutter.contains(.desktopItems) else { return nil }
        return await capturer.wallpaper(for: display.id).map { DesktopCover($0, over: display.frame) }
    }

    /// The one on the frozen screen, if it was there.
    private func openCamera(_ id: String, over area: CGRect) async throws -> CameraBubble {
        // Nothing may be on the screen yet, and a second shortcut must not start something else meanwhile.
        isFreezing = true
        defer { isFreezing = false }
        if let camera = await stage.takeCamera() { return camera }
        let camera = try stage.makeCamera(id, area)
        do { try await camera.open() } catch {
            camera.close()
            throw error
        }
        return camera
    }

    private func cameraFolder() throws -> URL {
        let folder = URL.untilNextLaunch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - Commands

    private func respond(to request: HostRequest) async -> HostResponse {
        switch request {
        case let .capture(target): await capture(target)
        case let .show(id, annotations, waits): await show(id, annotations: annotations, waits: waits)
        case let .compare(id, before): compare(id, before: before)
        }
    }

    private func capture(_ target: CaptureTarget) async -> HostResponse {
        guard capturer.isAuthorized else {
            return .failed(message: "PixelShot is not allowed to see the screen. Turn it on in System Settings, Privacy & Security, Screen & System Audio Recording.")
        }
        guard !isBusy else {
            return .failed(message: "PixelShot is busy with another capture.")
        }
        do {
            isFreezing = true
            defer { isFreezing = false }
            let displays = try await capturer.freeze(excluding: hiddenWindowIDs, showsPointer: false)
            isFreezing = false
            let proposal = try Self.proposal(for: target, in: displays)
            if let window = proposal?.window, let app = window.bundleIdentifier, preferences.unattendedApps.contains(app),
               let display = displays.first(where: { $0.id == proposal?.displayID }) {
                let image = try await capturer.captureWindow(window.id, scale: display.scale, showsPointer: false)
                return try await keep(image, from: display, kind: .window, window: window).map(HostResponse.captured) ?? .cancelled
            }
            let outcome = await stage.run(
                displays, mode: proposal?.window == nil ? .area : .window, request: StageModel.Request(proposal: proposal)
            )
            return try await handle(outcome).map(HostResponse.captured) ?? .cancelled
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    private static func proposal(
        for target: CaptureTarget, in displays: [FrozenDisplay]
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

    // MARK: - Opening

    /// Pictures and movies from anywhere else. Each one becomes a capture of the history, and the file stays as it is.
    func open(_ files: [URL]) {
        attempt {
            // A file can be what starts the app.
            await self.loading?.value
            for file in files { try await self.edit(self.library.add(contentsOf: file).id) }
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = true
        NSApp.activate()
        if panel.runModal() == .OK { open(panel.urls) }
    }

    func openClipboard() {
        guard let picture = NSPasteboard.general.picture else {
            return notices.show("There is no picture on the clipboard", symbol: "clipboard")
        }
        attempt { try await self.edit(self.library.add(picture.image, scale: picture.scale).id) }
    }

    // MARK: - Using a capture

    private enum Finished {
        case picture(FinishedPicture)
        case movie(URL)
    }

    private func copy(_ id: UUID, then finish: @escaping () -> Void) {
        withFinished(id) { record, content in
            switch content {
            case let .picture(picture): try await self.exporter.copy(picture, scale: record.scale)
            case let .movie(url): try self.exporter.copy(url, of: record)
            }
            finish()
        }
    }

    private func save(_ id: UUID, then finish: @escaping () -> Void) {
        withFinished(id) { record, content in
            switch content {
            case let .picture(picture): try await self.exporter.save(picture, of: record)
            case let .movie(url): try self.exporter.save(url, of: record)
            }
            finish()
        }
    }

    private func saveAs(_ id: UUID) {
        withFinished(id) { record, content in
            switch content {
            case let .picture(picture): try await self.saveAs(picture, of: record)
            case let .movie(url):
                guard let target = await SavePanel.ask(for: self.exporter.fileName(record), as: [.mpeg4Movie]) else { return }
                try self.exporter.save(url, to: target)
            }
        }
    }

    private func saveAs(_ picture: FinishedPicture, of record: ShotRecord) async throws {
        let chosen = preferences.picture.format
        let types = [chosen.type] + PictureFormat.allCases.filter { $0 != chosen }.map(\.type)
        guard let target = await SavePanel.ask(for: exporter.fileName(record), as: types) else { return }
        try await exporter.save(picture, of: record, to: target)
    }

    private func pin(_ id: UUID, then finish: @escaping () -> Void) {
        guard let record = library.record(id) else { return }
        attempt {
            if record.isRecording {
                self.pins.pin(self.library.store.movieURL(record), of: record, on: NSScreen.main)
            } else {
                try await self.pins.pin(self.library.rendered(record), scale: record.scale, on: NSScreen.main)
            }
            finish()
        }
    }

    private func copyText(_ id: UUID) {
        guard let record = library.record(id), !record.isRecording else { return }
        attempt {
            try await self.copyText {
                let text = try await self.library.text(of: id)
                return record.document.crop.map(text.inside) ?? text
            }
        }
    }

    private func copyText(on screen: NSScreen? = nil, reading: () async throws -> PictureText) async throws {
        notices.showProgress("Reading the text…", on: screen)
        let text: PictureText
        do {
            text = try await reading()
        } catch {
            notices.close()
            throw error
        }
        guard !text.isEmpty else { return notices.show("Nothing to read here", symbol: "text.viewfinder", on: screen) }
        exporter.copy(text.string)
        notices.show(text.lines.isEmpty ? "Code copied" : "Text copied", detail: text.string.replacing(/\s+/, with: " "), on: screen)
    }

    private func handOff(_ id: UUID) {
        guard let record = library.record(id) else { return }
        exporter.copy(AgentHandoff.message(for: record))
        notices.show("Ready to paste", detail: String(localized: "Your agent will find the capture and what you drew."), symbol: "terminal")
    }

    private func readNewTexts() {
        guard preferences.readsText else { return }
        Task(priority: .utility) { await library.readTexts() }
    }

    private func dragFile(_ id: UUID) -> URL? {
        guard let record = library.record(id) else { return nil }
        if record.isRecording { return try? exporter.dragFile(library.store.movieURL(record), of: record) }
        if !record.document.changesPicture, preferences.picture == PictureOptions() {
            return try? exporter.dragFile(library.store.originalURL(id), of: record)
        }
        return (try? library.store.render(record)).flatMap { try? exporter.dragFile(.image($0), of: record) }
    }

    private func withFinished(_ id: UUID, _ work: @escaping (ShotRecord, Finished) async throws -> Void) {
        guard let record = library.record(id) else { return }
        attempt {
            let content: Finished = try await record.isRecording
                ? .movie(self.library.store.movieURL(record)) : .picture(.png(self.library.png(record)))
            try await work(record, content)
        }
    }

    // MARK: - Editing

    private func edit(_ id: UUID) {
        thumbnails.stack.remove(id)
        guard let record = library.record(id), !windows.focus(id) else { return }
        guard !record.isRecording else { return openMovie(record) }
        attempt { try self.open(self.makeEditor(record)) }
    }

    private func makeEditor(_ record: ShotRecord) throws -> EditorSession {
        let session = try EditorSession(
            record: record, image: library.store.image(record.id), wallpaper: library.store.wallpaper(record.id),
            style: preferences.annotationStyle, redactionLook: preferences.redactionLook,
            privacy: PrivacyReview(mode: preferences.privacyMode) { [library] in try await library.text(of: record.id) },
            actions: editorActions(record.id)
        )
        measureLikeBefore(session.model)
        return session
    }

    private func measureLikeBefore(_ editor: EditorModel) {
        editor.sensitivity = preferences.edgeSensitivity
        editor.onSensitivity = { [preferences] in preferences.edgeSensitivity = $0 }
    }

    private func open(_ session: EditorSession) {
        let record = session.record
        editors[record.id] = session
        windows.open(CaptureWindows.Content(
            id: record.id, title: record.title,
            size: CaptureWindows.size(
                for: CGSize(width: record.pixelWidth, height: record.pixelHeight), scale: record.scale,
                controls: CGSize(width: 290, height: 170), minimum: EditorView.minSize
            ),
            view: AnyView(EditorView(session: session)), hasChanges: { session.hasChanges },
            warning: { String(localized: "Redacted areas are removed from the original for good.") },
            commit: { await self.finishEditing(session) },
            didClose: {
                self.editors[record.id] = nil
                self.preferences.annotationStyle = session.model.style
                self.preferences.annotationStyle.isFilled = false
                self.preferences.redactionLook = session.model.redactionLook
                if let privacy = session.model.privacy { self.preferences.privacyMode = privacy.mode }
                session.didClose()
            }
        ))
        guard session.wallpaper == nil, let screen = NSScreen.main else { return }
        attempt { session.wallpaper = await self.capturer.wallpaper(for: screen.displayID) }
    }

    /// Opens it next to what it most likely replaces. The window offers the other captures too.
    private func compare(_ id: UUID) {
        guard let record = library.record(id), !record.isRecording else { return }
        guard let other = library.counterpart(of: record) else {
            return notices.show("There is nothing to compare it with yet", symbol: "square.split.2x1")
        }
        let (before, after) = record.createdAt < other.createdAt ? (record, other) : (other, record)
        attempt { try self.openComparison(before: before, after: after) }
    }

    private func join(_ ids: [UUID], isStacked: Bool) {
        attempt { try await self.edit(self.library.join(ids, isStacked: isStacked).id) }
    }

    private func openComparison(before: ShotRecord, after: ShotRecord) throws {
        // The pictures themselves. An arrow drawn on one of them is not a change of what it shows.
        let comparison = try Comparison(before: before, after: after) { [library] in try library.store.image($0.id) }
        windows.open(CaptureWindows.Content(
            id: UUID(), title: String(localized: "Before and After"),
            size: CaptureWindows.size(
                for: comparison.canvas, scale: comparison.scale, controls: CGSize(width: 48, height: 110), minimum: ComparisonView.minSize
            ),
            view: AnyView(ComparisonView(comparison: comparison, library: library) { image in
                self.attempt {
                    try await self.exporter.copy(.image(image), scale: comparison.scale)
                    self.notices.show("Copied both in one picture")
                }
            })
        ))
    }

    private func compare(_ id: UUID, before other: UUID) -> HostResponse {
        guard let after = library.find(id), let before = library.find(other) else {
            return .failed(message: "One of the captures is not in the history.")
        }
        guard !after.isRecording, !before.isRecording else { return .failed(message: "Only pictures can be compared.") }
        guard !isFreezing, !stage.isOpen else { return .failed(message: "PixelShot is busy with a capture.") }
        do {
            try openComparison(before: before, after: after)
            return .shown(after.document, problems: [])
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    /// Shows what a command has to say about a picture. In an editor that is already open the annotations appear
    /// without coming to the front, because the person may be busy with something else.
    private func show(_ id: UUID, annotations: [Annotation], waits: Bool) async -> HostResponse {
        guard let record = library.find(id) else { return .failed(message: "There is no capture \(id.uuidString) in the history.") }
        guard !record.isRecording else { return .failed(message: "Annotations go on pictures, and this is a recording.") }
        guard !isFreezing, !stage.isOpen else { return .failed(message: "PixelShot is busy with a capture.") }
        do {
            let current = editors[id]
            let session = try current ?? makeEditor(record)
            let hadChanges = session.hasChanges
            try session.model.apply(annotations)
            if current == nil { open(session) }
            // Closing the window shouldn't ask about something the person didn't do. A redaction does ask, since
            // keeping it destroys what is under it.
            if !hadChanges, session.model.document.redactions.isEmpty { _ = await keepEdits(session) }
            let problems = session.model.document.readingProblems(renderer: session.model.renderer, canvas: session.model.canvas)
            if waits { guard await session.untilClosed() else { return .cancelled } }
            return .shown(session.model.document, problems: problems)
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    private func openMovie(_ record: ShotRecord) {
        let session = MovieSession(
            record: record, movie: library.store.originalMovieURL(record.id), wallpaper: library.store.wallpaper(record.id),
            pointer: library.store.pointer(of: record.id), preferences: preferences,
            actions: MovieSession.Actions(
                copy: { try self.exporter.copy($0, of: record) },
                save: { try self.exporter.save($0, of: record) },
                keep: { try await self.keepMovieEdit($0, of: record) },
                saveSubtitles: { self.saveSubtitles($0, of: record) },
                finish: { self.windows.finish(record.id) }
            )
        )
        windows.open(CaptureWindows.Content(
            id: record.id, title: record.title,
            size: CaptureWindows.size(
                for: CGSize(width: record.pixelWidth, height: record.pixelHeight), scale: record.scale,
                controls: CGSize(width: 290, height: 200), minimum: MovieEditorView.minSize
            ),
            view: AnyView(MovieEditorView(session: session)), hasChanges: { session.hasChanges },
            warning: {
                session.redacts ? String(localized: "Redacted areas are removed from the original for good.")
                    : String(localized: "The original recording stays as it is.")
            },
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
        guard session.wallpaper == nil, let screen = NSScreen.main else { return }
        attempt { session.wallpaper = await self.capturer.wallpaper(for: screen.displayID) }
    }

    private func saveSubtitles(_ subtitles: String, of record: ShotRecord) {
        attempt {
            guard let type = UTType(filenameExtension: "srt"), let target = await SavePanel.ask(for: self.exporter.fileName(record), as: [type]) else { return }
            try Data(subtitles.utf8).write(to: target, options: .atomic)
        }
    }

    private func keepMovieEdit(_ kept: MovieSession.Kept, of recording: ShotRecord) async throws {
        var record = library.record(recording.id) ?? recording
        record.edit = kept.edit
        try await library.saveMovieEdit(record, kept)
        exporter.removeDragFiles(of: record.id)
        if preferences.copiesAutomatically { try exporter.copy(library.store.movieURL(record), of: record) }
    }

    private func editorActions(_ id: UUID) -> EditorSession.Actions {
        EditorSession.Actions(
            copy: { image, record in self.attempt { try await self.exporter.copy(.image(image), scale: record.scale) } },
            save: { image, record in self.attempt { try await self.exporter.save(.image(image), of: record) } },
            saveAs: { image, record in self.attempt { try await self.saveAs(.image(image), of: record) } },
            pin: { image, record in self.pins.pin(image, scale: record.scale, on: NSScreen.main) },
            copyText: { image in self.attempt { try await self.copyText { try await TextReader().read(image) } } },
            handOff: {
                self.windows.finish(id) { self.handOff(id) }
            },
            dragFile: { image, record in try? self.exporter.dragFile(.image(image), of: record) },
            finish: { self.windows.finish(id) }
        )
    }

    private func finishEditing(_ session: EditorSession) async -> Bool {
        guard let image = session.rendered() else { return false }
        if session.hasChanges {
            guard await keepEdits(session) else { return false }
            // Copying again replaces the version from before the edit, which may show what is now redacted.
            do {
                if preferences.copiesAutomatically { try await exporter.copy(.image(image), scale: session.record.scale) }
            } catch {
                present(error)
                return false
            }
        }
        session.didFinish()
        return true
    }

    private func keepEdits(_ session: EditorSession) async -> Bool {
        guard session.hasChanges else { return true }
        var record = library.record(session.record.id) ?? session.record
        record.document = session.model.document
        do {
            try await library.saveEdits(record, wallpaper: session.wallpaper)
            session.didSave()
            readNewTexts()
            exporter.removeDragFiles(of: record.id)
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
        alert.informativeText = String(localized: "Add it to the apps that can in System Settings, then open it again. Nothing leaves this Mac.")
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        screenAccess.show(from: nil)
    }
}
