import AppKit
import CoreMedia
import PixelKit
import ScreenCaptureKit
import VideoToolbox

final class ScreenCapturer: ScreenCapturing {
    var isAuthorized: Bool { CGPreflightScreenCaptureAccess() }
    private var known: SCShareableContent?

    func freeze(excluding excluded: [CGWindowID], showsPointer: Bool) async throws -> [FrozenDisplay] {
        let content = try await content(listing: excluded)
        // All displays start together, so they show the same moment, and right away. The list of windows is made while
        // macOS draws the pictures.
        let captures = NSScreen.screens.map { screen in
            (screen, Task.immediate { try await Self.picture(of: screen, hiding: excluded, in: content, showsPointer: showsPointer) })
        }
        let windows = Self.visibleWindows(excluding: excluded)
        var displays: [FrozenDisplay] = []
        for (screen, picture) in captures {
            let (id, scale) = (screen.displayID, screen.backingScaleFactor)
            try await displays.append(FrozenDisplay(
                id: id, frame: screen.frame, scale: scale, image: picture.value,
                windows: windows.compactMap { $0.frozen(on: CGDisplayBounds(id), scale: scale) }
            ))
        }
        return displays
    }

    func prepare(toExclude windows: [CGWindowID]) async { _ = try? await content(listing: windows) }

    /// What is on the screen as macOS lists it, which takes about as long as a picture. Only hiding a window needs it, and
    /// the last list is good for as long as that window and the displays are in it: whatever opened later still shows up.
    private func content(listing windows: [CGWindowID]) async throws -> SCShareableContent? {
        guard !windows.isEmpty else { return nil }
        if let known, windows.allSatisfy({ id in known.windows.contains { $0.windowID == id } }),
           NSScreen.screens.allSatisfy({ screen in
               known.displays.contains { $0.displayID == screen.displayID && $0.frame == CGDisplayBounds(screen.displayID) }
           }) { return known }
        known = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        return known
    }

    private static func picture(
        of screen: NSScreen, hiding excluded: [CGWindowID], in content: SCShareableContent?, showsPointer: Bool
    ) async throws -> CGImage {
        let id = screen.displayID
        let bounds = CGDisplayBounds(id)
        let configuration = SCScreenshotConfiguration()
        configuration.width = Int((bounds.width * screen.backingScaleFactor).rounded())
        configuration.height = Int((bounds.height * screen.backingScaleFactor).rounded())
        configuration.showsCursor = showsPointer
        let output: SCScreenshotOutput
        if let content {
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.displayUnavailable }
            let hidden = content.windows.filter { excluded.contains($0.windowID) }
            let filter = SCContentFilter(display: display, excludingWindows: hidden)
            output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: configuration)
        } else {
            output = try await SCScreenshotManager.captureScreenshot(rect: bounds, configuration: configuration)
        }
        guard let image = output.sdrImage else { throw CaptureError.displayUnavailable }
        return image
    }

    func captureWindow(_ id: CGWindowID, scale: CGFloat, showsPointer: Bool) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowUnavailable }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = Self.configuration(size: filter.contentRect.size, scale: CGFloat(filter.pointPixelScale))
        configuration.showsCursor = showsPointer
        configuration.ignoreShadowsSingleWindow = true
        configuration.backgroundColor = .clear
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// Reads the wallpaper as drawn, which also works for dynamic and video wallpapers, and falls back
    /// to the file macOS reports when that window can't be found.
    func wallpaper(for display: CGDirectDisplayID) async -> CGImage? {
        if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
           let target = content.displays.first(where: { $0.displayID == display }),
           let window = content.windows.first(where: {
               $0.windowLayer < Int(CGWindowLevelForKey(.desktopIconWindow))
                   && $0.title?.hasPrefix("Wallpaper") == true && $0.frame.contains(target.frame)
           }) {
            let filter = SCContentFilter(display: target, including: [window])
            let configuration = Self.configuration(size: filter.contentRect.size, scale: CGFloat(filter.pointPixelScale))
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) {
                return image
            }
        }
        guard let screen = NSScreen.screens.first(where: { $0.displayID == display }),
              let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        return try? ImageFile.read(url)
    }

    func frames(
        of region: PixelRect, on displayID: CGDirectDisplayID, scale: CGFloat, excluding excluded: [CGWindowID]
    ) -> AsyncThrowingStream<CGImage, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(4)) { continuation in
            let output = FrameOutput(continuation)
            let task = Task {
                do {
                    let content = try await Self.contentWithNotifications()
                    guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                        throw CaptureError.displayUnavailable
                    }
                    let configuration = Self.configuration(of: region, scale: scale)
                    configuration.showsCursor = false
                    configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                    // A notification over a page that scrolls is a part that never fits.
                    let filter = Self.filterWithoutPanels(display, in: content, excluding: excluded, hidesNotifications: true)
                    let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
                    try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
                    try await stream.startCapture()
                    // Holds the stream until the consumer stops listening.
                    while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
                    try? await stream.stopCapture()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func record(
        _ target: RecordingTarget, on display: FrozenDisplay, options: RecordingOptions, including panels: [CGWindowID],
        hidesNotifications: Bool
    ) async throws -> any ScreenRecording {
        let content = try await Self.contentWithNotifications()
        let filter: SCContentFilter
        let configuration: SCStreamConfiguration
        var windowID: CGWindowID?
        switch target {
        case let .area(region):
            guard let live = content.displays.first(where: { $0.displayID == display.id }) else { throw CaptureError.displayUnavailable }
            filter = Self.filterWithoutPanels(live, in: content, including: panels, hidesNotifications: hidesNotifications)
            // Video needs even sides. Dropping a row is invisible, while stretching the picture blurs all of it.
            let even = PixelRect(x: region.x, y: region.y, width: max(region.width & ~1, 2), height: max(region.height & ~1, 2))
            configuration = Self.configuration(of: even, scale: display.scale)
        case let .window(window):
            guard let live = content.windows.first(where: { $0.windowID == window.id }) else { throw CaptureError.windowUnavailable }
            windowID = window.id
            filter = SCContentFilter(desktopIndependentWindow: live)
            configuration = Self.configuration(size: filter.contentRect.size, scale: CGFloat(filter.pointPixelScale))
            configuration.width += configuration.width & 1
            configuration.height += configuration.height & 1
            configuration.ignoreShadowsSingleWindow = true
        }
        configuration.showsCursor = options.showsPointer
        configuration.showMouseClicks = options.highlightsClicks
        // Highlighted clicks only work with this format.
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        // Movies are read as if they were sRGB, so the colours of the display would come out wrong.
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.framesPerSecond))
        configuration.capturesAudio = options.recordsSystemAudio
        configuration.excludesCurrentProcessAudio = true
        if let microphone = options.microphoneID {
            configuration.captureMicrophone = true
            configuration.microphoneCaptureDeviceID = microphone
        }
        return try await StreamRecording(filter: filter, configuration: configuration, window: windowID, display: display.id)
    }

    /// The stage can still be on screen when the first frame is taken. Leaving out the whole app covers it, and only
    /// its ordinary windows, such as the editor, are put back.
    private static func filterWithoutPanels(
        _ display: SCDisplay, in content: SCShareableContent, excluding excluded: [CGWindowID] = [], including panels: [CGWindowID] = [],
        hidesNotifications: Bool
    ) -> SCContentFilter {
        func isOwn(_ app: SCRunningApplication) -> Bool { app.processID == getpid() }
        // The whole app, because the next notification has no window yet.
        func isNotifying(_ app: SCRunningApplication) -> Bool {
            hidesNotifications && app.bundleIdentifier == ScreenClutter.notificationCenter
        }
        let kept = content.windows.filter { window in
            guard let app = window.owningApplication else { return false }
            if isNotifying(app) { return window.windowLayer < 0 }
            return isOwn(app) && !excluded.contains(window.windowID) && (window.windowLayer == 0 || panels.contains(window.windowID))
        }
        return SCContentFilter(
            display: display, excludingApplications: content.applications.filter { isOwn($0) || isNotifying($0) }, exceptingWindows: kept
        )
    }

    /// Also what isn't on the screen, since that is where Notification Center is until something arrives.
    private static func contentWithNotifications() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    }

    private static func configuration(of region: PixelRect, scale: CGFloat) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(
            x: CGFloat(region.x) / scale, y: CGFloat(region.y) / scale,
            width: CGFloat(region.width) / scale, height: CGFloat(region.height) / scale
        )
        configuration.width = region.width
        configuration.height = region.height
        return configuration
    }

    private static func configuration(size: CGSize, scale: CGFloat) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = Int((size.width * scale).rounded())
        configuration.height = Int((size.height * scale).rounded())
        configuration.showsCursor = false
        configuration.captureResolution = .best
        return configuration
    }

    private struct VisibleWindow {
        let id: CGWindowID
        let bounds: CGRect
        let title: String?
        let appName: String?
        let bundleIdentifier: String?

        func frozen(on display: CGRect, scale: CGFloat) -> FrozenWindow? {
            guard bounds.intersects(display) else { return nil }
            let local = CGRect(
                x: (bounds.minX - display.minX) * scale, y: (bounds.minY - display.minY) * scale,
                width: bounds.width * scale, height: bounds.height * scale
            ).integral
            return FrozenWindow(
                id: id, frame: PixelRect(local), title: title, appName: appName, bundleIdentifier: bundleIdentifier
            )
        }
    }

    /// Ordinary windows from front to back. `CGWindowList` guarantees that order.
    private static func visibleWindows(excluding excluded: [CGWindowID]) -> [VisibleWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (list as? [[CFString: Any]] ?? []).compactMap { info in
            guard info[kCGWindowLayer] as? Int == 0, (info[kCGWindowAlpha] as? Double ?? 1) > 0,
                  let id = info[kCGWindowNumber] as? CGWindowID, !excluded.contains(id),
                  let dictionary = info[kCGWindowBounds] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.width > 40, bounds.height > 40
            else { return nil }
            let app = (info[kCGWindowOwnerPID] as? pid_t).flatMap(NSRunningApplication.init(processIdentifier:))
            return VisibleWindow(
                id: id, bounds: bounds, title: info[kCGWindowName] as? String,
                appName: app?.localizedName ?? info[kCGWindowOwnerName] as? String,
                bundleIdentifier: app?.bundleIdentifier
            )
        }
    }
}

private nonisolated final class FrameOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "PixelShot.scroll-frames")
    private let continuation: AsyncThrowingStream<CGImage, Error>.Continuation

    init(_ continuation: AsyncThrowingStream<CGImage, Error>.Continuation) {
        self.continuation = continuation
    }

    func stream(_: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of _: SCStreamOutputType) {
        // Frames without new content arrive too, and carry no image.
        guard let pixels = buffer.imageBuffer else { return }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image)
        if let image { continuation.yield(image) }
    }

    func stream(_: SCStream, didStopWithError error: Error) {
        continuation.finish(throwing: error)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }
}
