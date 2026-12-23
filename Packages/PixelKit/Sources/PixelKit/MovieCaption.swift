import CoreGraphics
import CoreImage
import CoreText
import Foundation
import Synchronization

/// What is said in a part of a recording, for people who don't hear it.
public struct MovieCaption: Codable, Hashable, Identifiable, Sendable {
    public private(set) var id = UUID()
    public var text: String
    public fileprivate(set) var start: TimeInterval
    public fileprivate(set) var end: TimeInterval

    init(_ text: String, start: TimeInterval, end: TimeInterval) {
        self.text = text
        self.start = start
        self.end = end
    }

    public func isShown(at moment: TimeInterval) -> Bool { start <= moment && moment < end }

    /// Two short lines, which is what can be read while something else happens.
    private static let letters = 72
    /// Whoever stops for longer is starting something new.
    private static let pause: TimeInterval = 0.7
    /// Long enough to be noticed.
    private static let shortest: TimeInterval = 1

    /// Breaks what was said where people stop, where sentences end, and before there is too much to read.
    public static func captions(of words: [SpeechReader.Word]) -> [MovieCaption] {
        var captions: [MovieCaption] = []
        for word in words {
            if let last = captions.last, word.start - last.end < pause, last.text.count + word.text.count <= letters,
               !(last.text.endsSentence && last.text.count > letters / 3) {
                captions[captions.count - 1].text += word.text
                captions[captions.count - 1].end = word.end
            } else {
                captions.append(MovieCaption(word.text, start: word.start, end: word.end))
            }
        }
        for index in captions.indices {
            captions[index].text = captions[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
            let next = index + 1 < captions.count ? captions[index + 1].start : .infinity
            // Without the short gaps between two of them, which only flicker.
            let end = max(captions[index].end, captions[index].start + shortest)
            captions[index].end = next - end < pause ? next : end
        }
        return captions.filter { !$0.text.isEmpty }
    }
}

private extension String {
    var endsSentence: Bool { trimmingCharacters(in: .whitespaces).last.map { ".?!…。？！।".contains($0) } ?? false }
}

extension MovieLook {
    public mutating func setCaptions(_ captions: [MovieCaption]) { self.captions = captions.sorted { $0.start < $1.start } }
    public func caption(at moment: TimeInterval) -> MovieCaption? { captions.last { $0.isShown(at: moment) } }

    /// Where a new one would go, or nil when there is no room.
    private func room(forCaptionAt moment: TimeInterval, duration: TimeInterval) -> ClosedRange<TimeInterval>? {
        guard caption(at: moment) == nil else { return nil }
        let end = min(captions.first { $0.start > moment }?.start ?? duration, moment + 2)
        // At the very end it starts earlier.
        let start = max(captions.last { $0.end <= moment }?.end ?? 0, min(moment, end - 1))
        return end - start < MovieEdit.shortest ? nil : start ... end
    }

    public func canAddCaption(at moment: TimeInterval, duration: TimeInterval) -> Bool { room(forCaptionAt: moment, duration: duration) != nil }

    public mutating func addCaption(_ text: String, at moment: TimeInterval, duration: TimeInterval) {
        guard let room = room(forCaptionAt: moment, duration: duration) else { return }
        setCaptions(captions + [MovieCaption(text, start: room.lowerBound, end: room.upperBound)])
    }

    public mutating func writeCaption(_ id: MovieCaption.ID, _ text: String) {
        captions.firstIndex { $0.id == id }.map { captions[$0].text = text }
    }

    public mutating func removeCaption(_ id: MovieCaption.ID) { captions.removeAll { $0.id == id } }

    /// Its ends stop at the ones next to it, because only one can be read at a time.
    public mutating func startCaption(_ id: MovieCaption.ID, at moment: TimeInterval) {
        guard let index = captions.firstIndex(where: { $0.id == id }) else { return }
        let first = index > 0 ? captions[index - 1].end : 0
        captions[index].start = max(first, min(moment, captions[index].end - MovieEdit.shortest))
    }

    public mutating func endCaption(_ id: MovieCaption.ID, at moment: TimeInterval, duration: TimeInterval) {
        guard let index = captions.firstIndex(where: { $0.id == id }) else { return }
        let last = index + 1 < captions.count ? captions[index + 1].start : duration
        captions[index].end = min(last, max(moment, captions[index].start + MovieEdit.shortest))
    }

    public mutating func moveCaption(_ id: MovieCaption.ID, to start: TimeInterval, duration: TimeInterval) {
        guard let index = captions.firstIndex(where: { $0.id == id }) else { return }
        let length = captions[index].end - captions[index].start
        let first = index > 0 ? captions[index - 1].end : 0
        let last = index + 1 < captions.count ? captions[index + 1].start : duration
        captions[index].start = max(first, min(start, last - length))
        captions[index].end = captions[index].start + length
    }
}

extension MovieEdit {
    /// The captions as they play in the finished movie, in the format that every player and video site reads.
    public var subtitles: String {
        var number = 0
        return look.captions.reduce(into: "") { file, caption in
            // Both ends may have been cut, and what stays plays without a gap.
            let stays = clips.filter { $0.start < caption.end && caption.start < $0.end }
            guard let first = stays.first, let last = stays.last, !caption.text.isEmpty else { return }
            let start = playedTime(at: max(first.start, caption.start), in: first)
            let end = playedTime(at: min(last.end, caption.end), in: last)
            guard end - start > 0.1 else { return }
            number += 1
            file += "\(number)\n\(Self.stamp(start)) --> \(Self.stamp(end))\n\(caption.text)\n\n"
        }
    }

    private func playedTime(at moment: TimeInterval, in clip: Clip) -> TimeInterval {
        clips.prefix { $0 != clip }.reduce(0) { $0 + $1.length } + (moment - clip.start) / clip.speed
    }

    private static func stamp(_ time: TimeInterval) -> String {
        let thousandths = Int((time * 1000).rounded())
        return String(
            format: "%02d:%02d:%02d,%03d", thousandths / 3_600_000, thousandths / 60_000 % 60, thousandths / 1000 % 60, thousandths % 1000
        )
    }

    /// The silence between two captions that is worth cutting.
    private static let longestPause: TimeInterval = 1
    /// How much of it stays on each side, so that nobody sounds out of breath.
    private static let breath: TimeInterval = 0.25

    private var pauses: [ClosedRange<TimeInterval>] {
        zip(look.captions, look.captions.dropFirst()).compactMap { one, next in
            next.start - one.end > Self.longestPause ? (one.end + Self.breath) ... (next.start - Self.breath) : nil
        }
    }

    /// Whether any of it is still there.
    public var hasPauses: Bool { pauses.contains { pause in clips.contains { $0.start < pause.upperBound - 0.01 && pause.lowerBound + 0.01 < $0.end } } }

    public mutating func cutPauses() { pauses.forEach { cut($0) } }
}

/// Draws the captions over the finished picture, one after the other.
final class CaptionPainter: Sendable {
    private let captions: [MovieCaption]
    private let isOnTop: Bool
    /// Where the recording is, from the lower left corner.
    private let target: CGRect
    /// The last one, since each stays for many pictures. All of a long recording would take too much memory.
    private let drawn = Mutex<(id: MovieCaption.ID, picture: CIImage)?>(nil)

    init?(_ look: MovieLook, target: CGRect) {
        guard look.showsCaptions, !look.captions.isEmpty else { return nil }
        captions = look.captions
        isOnTop = look.hasCaptionsOnTop
        self.target = target
    }

    func picture(at moment: TimeInterval) -> CIImage? {
        guard let caption = captions.last(where: { $0.isShown(at: moment) }), !caption.text.isEmpty else { return nil }
        return drawn.withLock { drawn in
            if let drawn, drawn.id == caption.id { return drawn.picture }
            guard let image = Self.image(of: caption.text, over: target.size) else { return nil }
            let margin = target.height * 0.05
            let bottom = isOnTop ? target.maxY - margin - CGFloat(image.height) : target.minY + margin
            let picture = CIImage(cgImage: image).transformed(by: CGAffineTransform(
                translationX: (target.midX - CGFloat(image.width) / 2).rounded(), y: bottom.rounded()
            ))
            drawn = (caption.id, picture)
            return picture
        }
    }

    private static func image(of text: String, over area: CGSize) -> CGImage? {
        // As easy to read on a tall video as on a wide one.
        let size = max(12, (area.width * area.height).squareRoot() * 0.034)
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let block = TextBlock.balanced(text, font: font, color: .white, width: area.width * 0.8)
        let padding = CGSize(width: (size * 0.6).rounded(), height: (size * 0.35).rounded())
        let frame = CGRect(x: 0, y: 0, width: ceil(block.size.width) + padding.width * 2, height: ceil(block.size.height) + padding.height * 2)
        guard let context = CGContext(
            data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: frame.height)
        context.scaleBy(x: 1, y: -1)
        let radius = min(size * 0.4, frame.height / 2)
        context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        // The same plate as the one of the pressed keys.
        context.setFillColor(CGColor(srgbRed: 0.06, green: 0.06, blue: 0.06, alpha: 0.82))
        context.fillPath()
        block.draw(at: CGPoint(x: padding.width, y: padding.height), isCentered: true, in: context)
        return context.makeImage()
    }
}
