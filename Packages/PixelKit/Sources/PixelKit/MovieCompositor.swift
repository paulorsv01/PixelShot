import AVFoundation
import CoreImage

/// Draws the pictures of a movie, each from what was recorded at that moment.
protocol MoviePainter: Sendable {
    /// `time` is the one of the movie that is being made. The picture starts at zero and fills all of it.
    func paint(_ screen: CIImage, camera: CIImage?, at time: TimeInterval) -> CIImage
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol, Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    var requiredSourceTrackIDs: [NSValue]? { ([screen] + [camera].compactMap(\.self)).map { NSNumber(value: $0) } }
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let screen: CMPersistentTrackID
    let camera: CMPersistentTrackID?
    let painter: any MoviePainter

    init(timeRange: CMTimeRange, screen: CMPersistentTrackID, camera: CMPersistentTrackID?, painter: any MoviePainter) {
        self.timeRange = timeRange
        self.screen = screen
        self.camera = camera
        self.painter = painter
    }
}

final class MovieCompositor: NSObject, AVVideoCompositing, Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]
    private let context = CIContext(options: [.cacheIntermediates: false])

    func renderContextChanged(_: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? FrameInstruction,
              let screen = request.sourceFrame(byTrackID: instruction.screen), let output = request.renderContext.newPixelBuffer()
        else { return request.finish(with: MovieFileError.exportFailed) }
        let picture = instruction.painter.paint(
            CIImage(cvPixelBuffer: screen),
            camera: instruction.camera.flatMap(request.sourceFrame).map { CIImage(cvPixelBuffer: $0) },
            at: request.compositionTime.seconds
        )
        // In the colours of the recording, so that everything that is not covered stays as it was.
        CVBufferPropagateAttachments(screen, output)
        context.render(
            picture, to: output, bounds: CGRect(origin: .zero, size: request.renderContext.size),
            colorSpace: CVImageBufferGetColorSpace(screen)?.takeUnretainedValue() ?? CGColorSpace(name: CGColorSpace.sRGB)
        )
        request.finish(withComposedVideoFrame: output)
    }
}
