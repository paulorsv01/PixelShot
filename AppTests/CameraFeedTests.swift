import AVFoundation
import Testing
@testable import PixelShot

@MainActor @Suite(.timeLimit(.minutes(1))) struct CameraFeedTests {
    /// Stands in for one with a camera, which needs the main thread to stop.
    private nonisolated final class Session: AVCaptureSession, @unchecked Sendable {
        weak var layer: CALayer?
        let hadLayer = AsyncStream<Bool>.makeStream()

        override func stopRunning() { DispatchQueue.main.sync { _ = hadLayer.continuation.yield(layer != nil) } }
    }

    /// Turning the camera off on the frozen screen once froze the whole app, with the screen under it.
    @Test func `The picture stays until the camera is off, or both wait for each other`() async {
        let session = Session()
        autoreleasepool {
            let layer = CALayer()
            session.layer = layer
            RunningSession(session).stop(keeping: layer)
        }
        for await hadLayer in session.hadLayer.stream {
            #expect(hadLayer)
            break
        }
        while session.layer != nil { await Task.yield() }
    }
}
