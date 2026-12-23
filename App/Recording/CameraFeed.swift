import AVFoundation
import QuartzCore

/// A camera that is on. Tests replace it with one that needs no permission.
protocol CameraFeed: AnyObject {
    /// Shows what the camera sees.
    var layer: CALayer { get }
    var isMirrored: Bool { get set }
    /// Called once when the camera is unplugged or taken by the system.
    var onLoss: (() -> Void)? { get set }
    /// Returns once there is a picture to show.
    func start() async throws
    func stop()
    /// Starts a movie of its own and returns once it is running.
    func record(to url: URL) async throws
    func pauseMovie()
    func resumeMovie()
    /// Returns once the file is complete.
    func finishMovie() async
}

final class CameraSession: CameraFeed {
    var layer: CALayer { preview }
    var onLoss: (() -> Void)?
    var isMirrored = true { didSet { mirror() } }

    private let device: AVCaptureDevice
    private let preview = AVCaptureVideoPreviewLayer()
    private let running: RunningSession
    private let movie = AVCaptureMovieFileOutput()
    private let events = CameraMovieEvents()
    private var observers: [any NSObjectProtocol] = []

    init(id: String) throws {
        guard let device = AVCaptureDevice(uniqueID: id) else { throw RecordingError.cameraUnavailable }
        self.device = device
        let session = AVCaptureSession()
        session.sessionPreset = .high
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input), session.canAddOutput(movie) else { throw RecordingError.cameraUnavailable }
        session.addInput(input)
        session.addOutput(movie)
        running = RunningSession(session)
        preview.session = session
        preview.videoGravity = .resizeAspectFill
        mirror()
    }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func start() async throws {
        observe(AVCaptureDevice.wasDisconnectedNotification, of: device)
        observe(AVCaptureSession.runtimeErrorNotification, of: running.session)
        try await running.start()
    }

    func stop() {
        onLoss = nil
        running.stop(keeping: preview)
    }

    func record(to url: URL) async throws {
        movie.startRecording(to: url, recordingDelegate: events)
        try await events.started()
    }

    func pauseMovie() { movie.pauseRecording() }
    func resumeMovie() { movie.resumeRecording() }

    func finishMovie() async {
        movie.stopRecording()
        await events.finished()
    }

    private func mirror() {
        guard let connection = preview.connection, connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = isMirrored
    }

    private func observe(_ name: Notification.Name, of object: AnyObject) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onLoss?()
                self?.onLoss = nil
            }
        })
    }
}

/// Turns the camera on and off away from the main actor, because both take long enough to be felt.
nonisolated final class RunningSession: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session: AVCaptureSession
    private let queue = DispatchQueue(label: "PixelShot.camera")
    private let output = AVCaptureVideoDataOutput()
    private var firstPicture: CheckedContinuation<Void, Error>?

    init(_ session: AVCaptureSession) {
        self.session = session
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.firstPicture = continuation
                self.session.startRunning()
                if !self.session.isRunning { self.answer(.failure(RecordingError.cameraUnavailable)) }
            }
            // A camera in use by something that doesn't share it stays black and says nothing.
            queue.asyncAfter(deadline: .now() + 6) { self.answer(.failure(RecordingError.cameraUnavailable)) }
        }
    }

    /// A session does part of its stopping on the main thread and waits for it, with a lock that a layer needs to go away. If the
    /// layer went away in the meantime, the main thread would wait for the session and the session for the main thread.
    @MainActor func stop(keeping layer: CALayer) {
        Task {
            await withCheckedContinuation { continuation in
                queue.async {
                    self.session.stopRunning()
                    continuation.resume()
                }
            }
            withExtendedLifetime(layer) {}
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput _: CMSampleBuffer, from _: AVCaptureConnection) {
        answer(.success(()))
        output.connections.forEach { $0.isEnabled = false }
    }

    private func answer(_ result: Result<Void, Error>) {
        firstPicture?.resume(with: result)
        firstPicture = nil
    }
}

private nonisolated final class CameraMovieEvents: NSObject, AVCaptureFileOutputRecordingDelegate {
    private let starts = AsyncThrowingStream<Void, Error>.makeStream()
    private let ends = AsyncStream<Void>.makeStream()

    func started() async throws { for try await _ in starts.stream { return } }
    func finished() async { for await _ in ends.stream {} }

    func fileOutput(_: AVCaptureFileOutput, didStartRecordingTo _: URL, from _: [AVCaptureConnection]) { starts.continuation.yield() }
    /// An error can still leave a good file, so whoever reads it finds out.
    func fileOutput(_: AVCaptureFileOutput, didFinishRecordingTo _: URL, from _: [AVCaptureConnection], error: Error?) {
        starts.continuation.finish(throwing: error)
        ends.continuation.finish()
    }
}
