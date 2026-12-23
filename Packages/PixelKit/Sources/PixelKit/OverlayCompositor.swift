import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// What was over a window while it was recorded. Nothing that floats over a window is part of its recording.
struct MovieOverlays: Sendable {
    let keys: KeyTrack
    let keyPictures: [KeyTrack.Label: CIImage]
    let camera: CameraTrack

    func draw(over screen: CIImage, camera picture: CIImage?, at time: TimeInterval) -> CIImage {
        var result = screen
        if let picture, let placement = camera.placement(at: time), placement.opacity > 0 {
            result = Self.draw(picture, placement, over: result, in: screen.extent)
        }
        if let (label, opacity) = keys.label(at: time), let picture = keyPictures[label] {
            let faded = opacity < 1
                ? picture.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)]) : picture
            result = faded.composited(over: result)
        }
        return result.cropped(to: screen.extent)
    }

    private static func draw(_ picture: CIImage, _ placement: CameraTrack.Placement, over screen: CIImage, in area: CGRect) -> CIImage {
        let frame = CGRect(
            x: placement.frame.minX * area.width, y: (1 - placement.frame.maxY) * area.height,
            width: placement.frame.width * area.width, height: placement.frame.height * area.height
        )
        let fill = max(frame.width / picture.extent.width, frame.height / picture.extent.height)
        let filled = picture
            .transformed(by: CGAffineTransform(translationX: -picture.extent.midX, y: -picture.extent.midY))
            .transformed(by: CGAffineTransform(scaleX: placement.isMirrored ? -fill : fill, y: fill))
            .transformed(by: CGAffineTransform(translationX: frame.midX, y: frame.midY))
        let radius = placement.roundness * min(frame.width, frame.height)
        let mask = CIFilter.roundedRectangleGenerator()
        mask.extent = frame
        mask.radius = Float(radius)
        mask.color = CIColor(red: 1, green: 1, blue: 1, alpha: placement.opacity)
        let blend = CIFilter.blendWithAlphaMask()
        blend.inputImage = filled
        blend.backgroundImage = screen
        blend.maskImage = mask.outputImage
        return blend.outputImage ?? screen
    }
}

final class OverlayInstruction: NSObject, AVVideoCompositionInstructionProtocol, Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    var requiredSourceTrackIDs: [NSValue]? { ([screen] + [camera].compactMap(\.self)).map { NSNumber(value: $0) } }
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let screen: CMPersistentTrackID
    let camera: CMPersistentTrackID?
    let overlays: MovieOverlays

    init(timeRange: CMTimeRange, screen: CMPersistentTrackID, camera: CMPersistentTrackID?, overlays: MovieOverlays) {
        self.timeRange = timeRange
        self.screen = screen
        self.camera = camera
        self.overlays = overlays
    }
}

final class OverlayCompositor: NSObject, AVVideoCompositing, Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]
    private let context = CIContext(options: [.cacheIntermediates: false])

    func renderContextChanged(_: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? OverlayInstruction,
              let screen = request.sourceFrame(byTrackID: instruction.screen), let output = request.renderContext.newPixelBuffer()
        else { return request.finish(with: MovieFileError.exportFailed) }
        let picture = instruction.overlays.draw(
            over: CIImage(cvPixelBuffer: screen),
            camera: instruction.camera.flatMap(request.sourceFrame).map { CIImage(cvPixelBuffer: $0) },
            at: request.compositionTime.seconds
        )
        // In the colours of the recording, so that everything that is not covered stays as it was.
        CVBufferPropagateAttachments(screen, output)
        context.render(
            picture, to: output, bounds: picture.extent,
            colorSpace: CVImageBufferGetColorSpace(screen)?.takeUnretainedValue() ?? CGColorSpace(name: CGColorSpace.sRGB)
        )
        request.finish(withComposedVideoFrame: output)
    }
}
