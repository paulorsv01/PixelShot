import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import PixelKit

/// Draws synthetic screens whose exact measurements are known.
struct Canvas {
    let context: CGContext
    let height: Int

    init(width: Int, height: Int, background: CGColor = .white) {
        context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        self.height = height
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }

    func fill(_ rect: PixelRect, _ color: CGColor) {
        context.setFillColor(color)
        context.fill(CGRect(x: rect.x, y: height - rect.maxY, width: rect.width, height: rect.height))
    }

    /// Writes a line whose top-left corner is at a point.
    func write(_ text: String, x: Int, y: Int, size: CGFloat, _ color: CGColor = .gray(0.1)) {
        let font = CTFontCreateUIFontForLanguage(.system, size, nil)!
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
        context.textPosition = CGPoint(x: CGFloat(x), y: CGFloat(height - y) - CTFontGetAscent(font))
        CTLineDraw(line, context)
    }

    /// Keeps the edges of the pixels sharp when it enlarges them.
    func draw(_ image: CGImage, in rect: PixelRect) {
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: rect.x, y: height - rect.maxY, width: rect.width, height: rect.height))
    }

    var image: CGImage { context.makeImage()! }
    var buffer: PixelBuffer { PixelBuffer(image)! }
}

extension CGColor {
    static func gray(_ value: CGFloat) -> CGColor { CGColor(srgbRed: value, green: value, blue: value, alpha: 1) }
    static let blue = CGColor(srgbRed: 0.1, green: 0.4, blue: 0.95, alpha: 1)
}

extension PixelBuffer {
    func color(_ x: Int, _ y: Int) -> [UInt8] {
        let start = (y * width + x) * 4
        return Array(bytes[start ..< start + 4])
    }
}

struct TemporaryFolder: ~Copyable {
    let url = FileManager.default.temporaryDirectory.appending(path: "PixelKitTests-\(UUID().uuidString)")
    static func created() throws -> TemporaryFolder {
        let folder = TemporaryFolder()
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        return folder
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Movies whose content is known at every moment: each colour fills the frame for one second.
enum SyntheticMovie {
    static let red = CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)
    static let green = CGColor(srgbRed: 0.1, green: 0.8, blue: 0.1, alpha: 1)

    static func write(_ colors: [CGColor], audioTracks: Int = 0, to url: URL, framesPerSecond: Int = 10) async throws {
        let (width, height) = (160, 120)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            // What macOS writes into the recordings of a screen.
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        let audio = (0 ..< audioTracks).map { _ in
            AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
            ])
        }
        for input in [video] + audio {
            input.expectsMediaDataInRealTime = false
            writer.add(input)
        }
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        // The writer holds one track back until the others catch up, so feeding them in a fixed order can wait forever.
        // Here each one gets its next sample as soon as it takes it.
        var pending: [(input: AVAssetWriterInput, samples: [() throws -> Void])] = audio.map { input in
            (input, colors.indices.map { second in { input.append(try tone(startingAt: second)) } })
        }
        pending.append((video, (0 ..< colors.count * framesPerSecond).map { frame in
            {
                let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(framesPerSecond))
                adaptor.append(pixels(colors[frame / framesPerSecond], width: width, height: height), withPresentationTime: time)
            }
        }))
        while !pending.isEmpty {
            for index in pending.indices.reversed() {
                while !pending[index].samples.isEmpty, pending[index].input.isReadyForMoreMediaData {
                    try pending[index].samples.removeFirst()()
                }
                if pending[index].samples.isEmpty { pending.remove(at: index).input.markAsFinished() }
            }
            try await Task.sleep(for: .milliseconds(2))
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(colors.count), timescale: 1))
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    private static func pixels(_ color: CGColor, width: Int, height: Int) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer!, []) }
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer!), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return buffer!
    }

    /// One second of a quiet tone.
    private static func tone(startingAt second: Int) throws -> CMSampleBuffer {
        let rate = 44_100
        let samples = (0 ..< rate).map { Int16(sin(Double($0) * 440 * 2 * .pi / Double(rate)) * 3000) }
        var description = AudioStreamBasicDescription(
            mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &format
        )
        let block = try CMBlockBuffer(length: rate * 2)
        try samples.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        return try CMSampleBuffer(
            dataBuffer: block, formatDescription: format, numSamples: rate,
            sampleTimings: [CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
                presentationTimeStamp: CMTime(value: CMTimeValue(second), timescale: 1), decodeTimeStamp: .invalid
            )], sampleSizes: [2]
        )
    }
}

/// Which of the colours above an image shows in its middle, whatever compressing did to it.
enum Hue {
    case red, green, blue, other

    init(_ image: CGImage) throws {
        let color = try #require(PixelBuffer(image)).color(image.width / 2, image.height / 2)
        let (red, green, blue) = (Int(color[0]), Int(color[1]), Int(color[2]))
        self = if red > green + 60, red > blue + 60 { .red }
            else if green > red + 60, green > blue + 60 { .green }
            else if blue > red + 60, blue > green + 60 { .blue }
            else { .other }
    }
}
