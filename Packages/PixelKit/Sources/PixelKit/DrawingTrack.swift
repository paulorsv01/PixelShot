import CoreGraphics
import CoreImage
import Synchronization

/// What is over a recording at one moment.
public struct Drawing: Hashable, Sendable {
    public var layers: [Layer]
    public var ruler: Ruler
    public var live: LiveMeasurement?
    public var accent: Accent

    public init(layers: [Layer] = [], ruler: Ruler = .pixels, live: LiveMeasurement? = nil, accent: Accent) {
        self.layers = layers
        self.ruler = ruler
        self.live = live
        self.accent = accent
    }

    public var isEmpty: Bool { layers.isEmpty && live == nil }

    fileprivate var needsPixels: Bool { live != nil || ShotDocument(layers: layers).needsPixels }
}

public extension ShotRenderer {
    func draw(_ drawing: Drawing, canvas: CGRect, over background: PixelBuffer?, in context: CGContext) {
        drawLayers(drawing.layers, ruler: drawing.ruler, canvas: canvas, over: background, in: context)
        if let live = drawing.live { draw(live, accent: drawing.accent, canvas: canvas, over: background, in: context) }
    }
}

/// Everything that was drawn during a recording, and when.
public struct DrawingTrack: Sendable {
    struct Step: Sendable {
        let drawing: Drawing
        let start: TimeInterval
    }

    private(set) var steps: [Step] = []

    public init() {}

    public var isEmpty: Bool { steps.allSatisfy(\.drawing.isEmpty) }

    public mutating func show(_ drawing: Drawing, at time: TimeInterval) {
        guard steps.last?.drawing != drawing else { return }
        // Only the last change counts while the recording stands still.
        if let last = steps.last, last.start >= time { steps.removeLast() }
        steps.append(Step(drawing: drawing, start: time))
    }

    func step(at time: TimeInterval) -> Int? { steps.lastIndex { $0.start <= time } }

    public func drawing(at time: TimeInterval) -> Drawing? { step(at: time).map { steps[$0].drawing } }
}

/// Makes the pictures of a track, each one only once, because most frames show the same as the one before.
final class DrawingPictures: Sendable {
    private let track: DrawingTrack
    private let renderer: ShotRenderer
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let last = Mutex<(step: Int, picture: CIImage)?>(nil)

    init(_ track: DrawingTrack, scale: CGFloat) {
        self.track = track
        renderer = ShotRenderer(scale: scale)
    }

    func picture(at time: TimeInterval, over screen: CIImage) -> CIImage? {
        guard let step = track.step(at: time), !track.steps[step].drawing.isEmpty else { return nil }
        return last.withLock { last in
            if let last, last.step == step { return last.picture }
            guard let picture = render(track.steps[step].drawing, over: screen) else { return nil }
            last = (step, picture)
            return picture
        }
    }

    private func render(_ drawing: Drawing, over screen: CIImage) -> CIImage? {
        let size = screen.extent.size
        guard let canvas = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        canvas.translateBy(x: 0, y: size.height)
        canvas.scaleBy(x: 1, y: -1)
        // The shade of a line depends on what it is over.
        let background = drawing.needsPixels ? context.createCGImage(screen, from: screen.extent).flatMap(PixelBuffer.init) : nil
        renderer.draw(drawing, canvas: CGRect(origin: .zero, size: size), over: background, in: canvas)
        return canvas.makeImage().map { CIImage(cgImage: $0) }
    }
}
