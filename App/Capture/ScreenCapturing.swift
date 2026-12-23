import AppKit
import PixelKit

/// One display as it looked when the shortcut was pressed.
struct FrozenDisplay: Identifiable {
    let id: CGDirectDisplayID
    /// Position in AppKit's global coordinates, where windows are placed.
    let frame: CGRect
    /// Image pixels per screen point.
    let scale: CGFloat
    let image: CGImage
    /// Front to back.
    let windows: [FrozenWindow]

    var bounds: PixelRect { PixelRect(x: 0, y: 0, width: image.width, height: image.height) }

    /// As large as the rectangle, even where that leaves the display, as a window can.
    func picture(of rect: PixelRect) -> CGImage? {
        guard rect.intersection(bounds) != rect else { return image.cropping(to: rect.cgRect) }
        let context = CGContext(
            data: nil, width: rect.width, height: rect.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.draw(image, in: CGRect(x: -rect.x, y: rect.maxY - image.height, width: image.width, height: image.height))
        return context?.makeImage()
    }
}

struct FrozenWindow: Identifiable, Hashable {
    let id: CGWindowID
    /// Position in pixels of the display it is on. May extend past the edges.
    let frame: PixelRect
    let title: String?
    let appName: String?
    let bundleIdentifier: String?
}

/// The part of the system that sees the screen. Tests replace it with synthetic images.
protocol ScreenCapturing: AnyObject {
    var isAuthorized: Bool { get }
    /// Captures every display at once, leaving out the given windows of this app.
    func freeze(excluding windows: [CGWindowID], showsPointer: Bool) async throws -> [FrozenDisplay]
    /// Gets ready to leave out windows that just opened, so that the next `freeze` doesn't have to look for them.
    func prepare(toExclude windows: [CGWindowID]) async
    /// Captures a window on its own, without whatever covers it.
    func captureWindow(_ id: CGWindowID, scale: CGFloat, showsPointer: Bool) async throws -> CGImage
    func wallpaper(for display: CGDirectDisplayID) async -> CGImage?
    /// Live frames of a region, for scrolling captures.
    func frames(of region: PixelRect, on display: CGDirectDisplayID, scale: CGFloat, excluding windows: [CGWindowID])
        -> AsyncThrowingStream<CGImage, Error>
    /// Starts recording and returns once it is running. `including` are panels of this app that belong in the video.
    func record(
        _ target: RecordingTarget, on display: FrozenDisplay, options: RecordingOptions, including panels: [CGWindowID],
        hidesNotifications: Bool
    ) async throws -> any ScreenRecording
}

extension ScreenCapturing {
    /// What a recording sees now, without what this app puts over it.
    func pictures(of target: RecordingTarget, on display: FrozenDisplay) -> AsyncThrowingStream<CGImage, any Error> {
        switch target {
        case let .area(rect): frames(of: rect, on: display.id, scale: display.scale, excluding: [])
        case let .window(window):
            AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
                let task = Task {
                    do {
                        // Nothing says when a window changes.
                        while !Task.isCancelled {
                            continuation.yield(try await captureWindow(window.id, scale: display.scale, showsPointer: false))
                            try await Task.sleep(for: .milliseconds(300))
                        }
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }
}

enum CaptureError: LocalizedError {
    case displayUnavailable, windowUnavailable, areaOutsideDisplay

    var errorDescription: String? {
        switch self {
        case .displayUnavailable: String(localized: "That display is no longer connected.")
        case .windowUnavailable: String(localized: "That window is no longer open.")
        case .areaOutsideDisplay: String(localized: "That area is outside the display.")
        }
    }
}
