import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// Draws a capture and its layers. The editor, exports and the command line all go through here.
public struct ShotRenderer: Sendable {
    /// Image pixels per screen point. Line widths and text sizes are stored in points.
    public var scale: CGFloat
    /// Window captures already carry their own rounded, transparent corners.
    public var roundsCorners: Bool

    public init(scale: CGFloat = 1, roundsCorners: Bool = true) {
        self.scale = scale
        self.roundsCorners = roundsCorners
    }

    public func render(_ image: CGImage, document: ShotDocument, wallpaper: CGImage? = nil) -> CGImage? {
        guard let content = renderContent(image, document: document) else { return nil }
        guard document.backdrop.fill != .none else { return content }
        return frame(content, of: image, document: document, wallpaper: wallpaper)
    }

    /// Where the capture ends up inside the finished image, in pixels.
    public struct Layout: Hashable, Sendable {
        public let canvas: CGSize
        public let content: CGRect
        public let cornerRadius: CGFloat
    }

    public func layout(imageWidth: Int, imageHeight: Int, document: ShotDocument) -> Layout {
        let full = PixelRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        let visible = document.crop?.intersection(full) ?? full
        let size = CGSize(width: visible.width, height: visible.height)
        let backdrop = document.backdrop
        guard backdrop.fill != .none else {
            return Layout(canvas: size, content: CGRect(origin: .zero, size: size), cornerRadius: 0)
        }
        let padding = (max(size.width, size.height) * backdrop.padding).rounded()
        var canvas = CGSize(width: size.width + padding * 2, height: size.height + padding * 2)
        if let ratio = backdrop.ratio.value {
            if canvas.width / canvas.height < ratio {
                canvas.width = (canvas.height * ratio).rounded()
            } else {
                canvas.height = (canvas.width / ratio).rounded()
            }
        }
        let origin = CGPoint(
            x: ((canvas.width - size.width) / 2).rounded(), y: ((canvas.height - size.height) / 2).rounded()
        )
        return Layout(
            canvas: canvas, content: CGRect(origin: origin, size: size),
            cornerRadius: roundsCorners ? min(backdrop.cornerRadius * scale, min(size.width, size.height) / 2) : 0
        )
    }

    /// The capture with crop and layers, without the backdrop.
    public func renderContent(_ image: CGImage, document: ShotDocument) -> CGImage? {
        let image = pasting(document.layers, onto: image)
        guard document.crop != nil || !document.layers.allSatisfy(\.isPicture) else { return image }
        let full = PixelRect(x: 0, y: 0, width: image.width, height: image.height)
        let visible = document.crop?.intersection(full) ?? full
        guard let context = makeContext(width: visible.width, height: visible.height, like: image) else {
            return nil
        }
        context.translateBy(x: CGFloat(-visible.x), y: CGFloat(-visible.y))
        drawImage(image, in: full.cgRect, context: context)
        let background = document.needsPixels ? PixelBuffer(image) : nil
        drawLayers(document.layers, ruler: document.ruler, canvas: full.cgRect, over: background, in: context)
        return context.makeImage()
    }

    /// Paints redactions into the pixels themselves, so the covered content no longer exists. The pictures go with them, because
    /// one that stayed a layer would still have what is covered.
    public func burningRedactions(of document: ShotDocument, into image: CGImage) -> CGImage? {
        renderContent(image, document: ShotDocument(layers: document.layers.filter { $0.isRedaction || $0.isPicture }))
    }

    /// Expects a context whose origin is the top-left corner of the image, with the pictures on it. `background` is that image, which
    /// decides the colours of the measurements and of the redactions. The words of the layer that is `writing` are left to whoever is
    /// showing them being typed.
    public func drawLayers(
        _ layers: [Layer], ruler: Ruler, canvas: CGRect, over background: PixelBuffer?, writing: Layer.ID? = nil, in context: CGContext
    ) {
        drawRedactions(layers, over: background, in: context)
        drawSpotlights(layers, canvas: canvas, in: context)
        for layer in layers {
            draw(layer, among: layers, canvas: canvas, over: background, isWriting: layer.id == writing, in: context)
        }
        // Words go on top of every line, each in its own place, so nothing that is written is ever covered.
        let notes = noteFrames(of: layers, ruler: ruler, canvas: canvas)
        for layer in layers {
            guard let frame = notes[layer.id], let label = layer.label else { continue }
            drawNote(
                layer.id == writing ? nil : noteBlock(label, style: layer.style, canvas: canvas),
                in: frame, textSize: noteTextSize(for: layer.style), of: layer, in: context
            )
        }
        for readout in readouts(of: layers, ruler: ruler, canvas: canvas) {
            drawLabel(readout.text, in: readout.frame, context: context)
        }
    }

    private func drawRedactions(_ layers: [Layer], over background: PixelBuffer?, in context: CGContext) {
        let redactions = layers.compactMap { layer in
            if case let .redaction(rect) = layer.content { (area: rect.standardized.integral, look: layer.style.redaction) } else { nil }
        }
        for (index, redaction) in redactions.enumerated() {
            let mosaic = Mosaic(area: redaction.area, scale: scale, index: index)
            switch redaction.look {
            case .pixelated: mosaic.draw(over: background, in: context)
            case .solid:
                context.setFillColor(LayerColor.black.cgColor)
                context.fill(redaction.area)
            case .erased:
                // Whatever happens next, what was there is gone.
                mosaic.draw(over: background, in: context)
                Eraser(area: PixelRect(redaction.area), hidden: redactions.map { PixelRect($0.area) }).draw(over: background, in: context)
            }
        }
    }

    /// The numbers of the measurements, each in its own place.
    func readouts(of layers: [Layer], ruler: Ruler, canvas: CGRect) -> [(text: String, frame: CGRect)] {
        layers.reduce(into: []) { readouts, layer in
            guard let label = label(for: layer, ruler: ruler, canvas: canvas) else { return }
            let frame = labelFrame(label.text, center: label.center, canvas: canvas, avoiding: readouts.map(\.frame))
            readouts.append((label.text, frame))
        }
    }

    // MARK: - Layers

    private func drawSpotlights(_ layers: [Layer], canvas: CGRect, in context: CGContext) {
        let lit = layers.compactMap { layer -> CGRect? in
            if case let .spotlight(rect) = layer.content { rect.standardized } else { nil }
        }
        guard !lit.isEmpty else { return }
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55))
        context.fill(canvas)
        context.setBlendMode(.clear)
        for rect in lit {
            context.addPath(roundedPath(rect, radius: 8 * scale))
            context.fillPath()
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private func draw(
        _ layer: Layer, among layers: [Layer], canvas: CGRect, over background: PixelBuffer?, isWriting: Bool, in context: CGContext
    ) {
        let width = layer.style.lineWidth * scale
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(width)
        context.setStrokeColor(layer.style.color.cgColor)
        context.setFillColor(layer.style.color.cgColor)
        let hand = layer.style.isHandDrawn ? HandDrawing(id: layer.id, width: width) : nil

        switch layer.content {
        case .redaction, .spotlight, .picture:
            break
        case let .line(from, to):
            let bow = Bow(from: from, to: to, bend: layer.bend ?? 0)
            context.addLines(between: hand?.line(from: from, to: to, bend: bow.bend) ?? bow.points)
            context.strokePath()
        case let .arrow(from, to):
            let bow = Bow(from: from, to: to, bend: layer.bend ?? 0)
            if let hand { drawArrow(along: bow, width: width, by: hand, in: context) } else { drawArrow(along: bow, width: width, in: context) }
        case let .rectangle(rect):
            let rect = rect.standardized
            let isFilled = layer.style.isFilled
            context.addPath(hand.map { isFilled ? $0.area(of: rect) : $0.outline(of: rect) } ?? roundedPath(rect, radius: 4 * scale))
            isFilled ? context.fillPath() : context.strokePath()
        case let .ellipse(rect):
            let rect = rect.standardized
            let isFilled = layer.style.isFilled
            context.addPath(hand.map { isFilled ? $0.area(ofEllipseIn: rect) : $0.outline(ofEllipseIn: rect) }
                ?? CGPath(ellipseIn: rect, transform: nil))
            isFilled ? context.fillPath() : context.strokePath()
        case let .highlight(rect):
            context.setBlendMode(.multiply)
            context.setFillColor(layer.style.color.cgColor.copy(alpha: 0.45) ?? layer.style.color.cgColor)
            context.fill(rect.standardized)
        case let .freehand(points):
            context.addPath(HandDrawing.pencil(through: points, width: width))
            context.fillPath()
        case let .text(string, origin):
            let block = isWriting ? nil : textBlock(string, style: layer.style, width: layer.width)
            if layer.style.isFilled {
                drawNote(
                    block, in: textFrame(string, origin: origin, style: layer.style, width: layer.width),
                    textSize: textSize(for: layer.style), of: layer, in: context
                )
            } else {
                block?.draw(at: origin, in: context)
            }
        case let .loupe(loupe):
            drawLoupe(loupe, width: width, redacting: layers, canvas: canvas, over: background, in: context)
        case let .counter(center, number):
            drawCounter(number, center: center, style: layer.style, in: context)
        case .distance, .bounds, .guide:
            drawMeasurement(layer.content, accent: layer.accent ?? .yellow, canvas: canvas, over: background, in: context)
        }
    }

    private func drawArrow(along bow: Bow, width: CGFloat, in context: CGContext) {
        let length = bow.length
        guard length > 0 else { return }
        let to = bow.to
        let head = min(length, width * 4.2)
        // The shaft stops inside the head so its round cap never pokes through the tip.
        let end = 1 - head * 0.7 / length
        let neck = bow.point(at: end)
        let angle = atan2(to.y - neck.y, to.x - neck.x)
        context.addLines(between: bow.points(upTo: end))
        context.strokePath()
        context.move(to: to)
        for side in [-1.0, 1.0] {
            let corner = angle + .pi + side * 0.48
            context.addLine(to: CGPoint(x: to.x + cos(corner) * head, y: to.y + sin(corner) * head))
        }
        context.closePath()
        context.setLineWidth(width * 0.4)
        context.drawPath(using: .fillStroke)
    }

    /// Two quick strokes for the head, open like the ones people draw.
    private func drawArrow(along bow: Bow, width: CGFloat, by hand: HandDrawing, in context: CGContext) {
        let length = bow.length
        guard length > 0 else { return }
        let to = bow.to
        let shaft = hand.line(from: bow.from, to: to, bend: bow.bend)
        let before = shaft[shaft.count * 4 / 5]
        let angle = atan2(to.y - before.y, to.x - before.x)
        let head = min(length * 0.6, width * 5.5)
        context.addLines(between: shaft)
        for (index, side) in [-1.0, 1.0].enumerated() {
            let corner = angle + .pi + side * 0.52
            context.addLines(between: hand.line(
                from: CGPoint(x: to.x + cos(corner) * head, y: to.y + sin(corner) * head), to: to, index: index + 1
            ))
        }
        context.strokePath()
    }

    /// It shows the picture after the redactions, or it would be the way around them.
    private func drawLoupe(
        _ loupe: Loupe, width: CGFloat, redacting layers: [Layer], canvas: CGRect, over background: PixelBuffer?, in context: CGContext
    ) {
        let outline = roundedPath(loupe.frame, radius: 8 * scale)
        // What it shows is only marked when it can be seen, and tied to the loupe when that is somewhere else.
        if !loupe.frame.contains(loupe.source) {
            context.setLineWidth(max(1, width / 2))
            context.addPath(roundedPath(loupe.source, radius: 4 * scale))
            if !loupe.frame.intersects(loupe.source) {
                let middle = CGPoint(x: loupe.source.midX, y: loupe.source.midY)
                context.addLines(between: [loupe.source.edge(towards: loupe.center), loupe.frame.edge(towards: middle)])
            }
            context.strokePath()
            context.setLineWidth(width)
        }
        if let image = background?.image {
            context.saveGState()
            context.addPath(outline)
            context.clip()
            context.translateBy(x: loupe.center.x, y: loupe.center.y)
            context.scaleBy(x: loupe.zoom, y: loupe.zoom)
            context.translateBy(x: -loupe.source.midX, y: -loupe.source.midY)
            drawImage(image, in: canvas, context: context)
            drawRedactions(layers, over: background, in: context)
            context.restoreGState()
        }
        context.addPath(outline)
        context.strokePath()
    }

    private func drawCounter(_ number: Int, center: CGPoint, style: Layer.Style, in context: CGContext) {
        let radius = counterRadius(for: style)
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        textLine("\(number)", size: radius * 1.15, color: style.color.contrasting, isHandDrawn: style.isHandDrawn)
            .draw(center: center, in: context)
    }

    // MARK: - Measurements

    /// The lines of a measurement without its number, for one that is still changing.
    public func drawMeasurement(
        _ content: Layer.Content, accent: Accent, canvas: CGRect, over background: PixelBuffer?, in context: CGContext
    ) {
        let lines = lines(of: content, canvas: canvas)
        if case let .bounds(rect) = content {
            context.setFillColor(accent.cgColor.copy(alpha: 0.1) ?? accent.cgColor)
            context.fill(rect.cgRect)
        }
        context.setFillColor(Self.lineColor(accent, along: lines, over: background))
        context.fill(lines)
    }

    /// One point thick and on whole pixels, so they stay sharp. They never leave what they measure: the outer
    /// edges of the lines are its limits.
    func lines(of content: Layer.Content, canvas: CGRect) -> [CGRect] {
        let thickness = max(1, scale.rounded())
        switch content {
        case let .distance(from, to):
            let tick = Self.tick * thickness
            let isHorizontal = Self.isHorizontal(from, to)
            let line = isHorizontal
                ? CGRect(x: min(from.x, to.x).rounded(), y: from.y.rounded(.down), width: abs(to.x - from.x).rounded(), height: thickness)
                : CGRect(x: from.x.rounded(.down), y: min(from.y, to.y).rounded(), width: thickness, height: abs(to.y - from.y).rounded())
            let ends: [CGRect] = isHorizontal
                ? [line.minX, line.maxX - thickness].map { CGRect(x: $0, y: line.minY - tick, width: thickness, height: tick * 2 + thickness) }
                : [line.minY, line.maxY - thickness].map { CGRect(x: line.minX - tick, y: $0, width: tick * 2 + thickness, height: thickness) }
            return [line] + ends
        case let .bounds(rect):
            let rect = rect.cgRect
            return [
                CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: thickness),
                CGRect(x: rect.minX, y: rect.maxY - thickness, width: rect.width, height: thickness),
                CGRect(x: rect.minX, y: rect.minY, width: thickness, height: rect.height),
                CGRect(x: rect.maxX - thickness, y: rect.minY, width: thickness, height: rect.height),
            ]
        case let .guide(axis, position):
            return [axis == .horizontal
                ? CGRect(x: canvas.minX, y: CGFloat(position), width: canvas.width, height: thickness)
                : CGRect(x: CGFloat(position), y: canvas.minY, width: thickness, height: canvas.height)]
        default:
            return []
        }
    }

    /// A thin bright line is lost on a light background, so a deeper shade takes over there.
    private static func lineColor(_ accent: Accent, along lines: [CGRect], over background: PixelBuffer?) -> CGColor {
        guard let background else { return accent.cgColor }
        let samples = lines.flatMap { line in
            (0 ..< 16).compactMap { step -> Double? in
                let progress = (CGFloat(step) + 0.5) / 16
                return background.brightness(
                    x: Int(line.minX + line.width * progress), y: Int(line.minY + line.height * progress)
                )
            }
        }
        let isLight = samples.reduce(0, +) > 0.67 * Double(samples.count)
        return isLight ? accent.deepColor : accent.cgColor
    }

    /// How far the ends of a distance stand out, in line widths.
    private static let tick: CGFloat = 3

    private static func isHorizontal(_ from: CGPoint, _ to: CGPoint) -> Bool {
        abs(to.x - from.x) >= abs(to.y - from.y)
    }

    private func label(for layer: Layer, ruler: Ruler, canvas: CGRect) -> (text: String, center: CGPoint)? {
        switch layer.content {
        case let .bounds(rect):
            return (
                Self.readout(ruler.label(width: rect.width, height: rect.height), layer.label),
                CGPoint(x: rect.cgRect.midX, y: rect.cgRect.maxY + 14 * scale)
            )
        case let .distance(from, to):
            let text = Self.readout(ruler.label(Int(max(abs(to.x - from.x), abs(to.y - from.y)).rounded())), layer.label)
            let middle = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            let size = labelSize(text)
            let gap = (Self.tick + 3) * scale
            return (text, Self.isHorizontal(from, to)
                ? CGPoint(x: middle.x, y: middle.y - size.height / 2 - gap)
                : CGPoint(x: middle.x + size.width / 2 + gap, y: middle.y))
        case let .guide(axis, position):
            guard let label = layer.label, !label.isEmpty else { return nil }
            let size = labelSize(label)
            let gap = 8 * scale
            return (label, axis == .horizontal
                ? CGPoint(x: canvas.minX + size.width / 2 + gap, y: CGFloat(position) - size.height / 2 - gap / 2)
                : CGPoint(x: CGFloat(position) + size.width / 2 + gap / 2, y: canvas.minY + size.height / 2 + gap))
        default:
            return nil
        }
    }

    private static func readout(_ number: String, _ label: String?) -> String {
        [number, label].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: - Text

    /// The font of everything written on a picture.
    func font(size: CGFloat, isHandDrawn: Bool) -> CTFont {
        if isHandDrawn { return CTFontCreateWithName("ChalkboardSE-Bold" as CFString, size, nil) }
        return CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    }

    public func textSize(for style: Layer.Style) -> CGFloat { (10 + style.lineWidth * 3) * scale }

    public func counterRadius(for style: Layer.Style) -> CGFloat { (8 + style.lineWidth * 1.5) * scale }

    /// Around the words, with the colour behind them when the text is filled.
    public func textFrame(_ string: String, origin: CGPoint, style: Layer.Style, width: CGFloat? = nil) -> CGRect {
        let padding = textPadding(for: style)
        let size = textBlock(string, style: style, width: width).size
        return CGRect(
            origin: origin,
            size: CGSize(width: width ?? size.width + padding.width * 2, height: size.height + padding.height * 2)
        )
    }

    func textPadding(for style: Layer.Style) -> CGSize {
        style.isFilled ? notePadding(textSize: textSize(for: style)) : .zero
    }

    private func textBlock(_ string: String, style: Layer.Style, width: CGFloat?) -> TextBlock {
        TextBlock(
            string, font: font(size: textSize(for: style), isHandDrawn: style.isHandDrawn),
            color: style.isFilled ? style.color.contrasting : style.color,
            width: width.map { $0 - textPadding(for: style).width * 2 }
        )
    }

    private func drawNote(_ block: TextBlock?, in frame: CGRect, textSize: CGFloat, of layer: Layer, in context: CGContext) {
        context.setFillColor(layer.style.color.cgColor)
        context.addPath(layer.style.isHandDrawn
            ? HandDrawing(id: layer.id, width: layer.style.lineWidth * scale).area(of: frame)
            : roundedPath(frame, radius: textSize * 0.45))
        context.fillPath()
        let padding = notePadding(textSize: textSize)
        block?.draw(at: CGPoint(x: frame.minX + padding.width, y: frame.minY + padding.height), in: context)
    }

    private func textLine(_ string: String, size: CGFloat, color: LayerColor, isHandDrawn: Bool = false) -> TextBlock {
        TextBlock(string, font: font(size: size, isHandDrawn: isHandDrawn), color: color)
    }

    private func labelSize(_ text: String) -> CGSize {
        let size = textLine(text, size: 11 * scale, color: .white).size
        return CGSize(width: size.width + 12 * scale, height: size.height + 4 * scale)
    }

    /// A label that follows the pointer and changes sides where the canvas ends. `sample` is the colour under the pointer
    /// and what to say about it.
    public func drawLabel(
        _ text: String, sample: (color: PixelColor, text: String)? = nil, near pointer: CGPoint, canvas: CGRect, in context: CGContext
    ) {
        let own = labelSize(text)
        let frame = labelFrame(text, sample: sample?.text, near: pointer, canvas: canvas)
        drawPill(frame, in: context)
        textLine(text, size: 11 * scale, color: .white)
            .draw(center: CGPoint(x: frame.minX + own.width / 2, y: frame.midY), in: context)
        guard let sample else { return }
        let dot = CGRect(x: frame.minX + own.width, y: frame.midY - 5 * scale, width: 10 * scale, height: 10 * scale)
        context.setFillColor(sample.color.cgColor)
        context.fillEllipse(in: dot)
        // Black on the black label would look like no colour at all.
        context.setStrokeColor(LayerColor.white.cgColor.copy(alpha: 0.7) ?? LayerColor.white.cgColor)
        context.setLineWidth(scale)
        context.strokeEllipse(in: dot)
        textLine(sample.text, size: 11 * scale, color: .white)
            .draw(center: CGPoint(x: (dot.maxX + frame.maxX) / 2 - scale, y: frame.midY), in: context)
    }

    func labelFrame(_ text: String, sample: String?, near pointer: CGPoint, canvas: CGRect) -> CGRect {
        let own = labelSize(text)
        // Digits are all as wide, so the label only changes its size when the measurement does.
        let sampleWidth = sample.map { labelSize($0).width + 14 * scale } ?? 0
        let size = CGSize(width: own.width + sampleWidth, height: own.height)
        let gap = 12 * scale
        let fitsRight = pointer.x + gap + size.width <= canvas.maxX
        let fitsBelow = pointer.y + gap + size.height <= canvas.maxY
        return CGRect(
            x: fitsRight ? pointer.x + gap : pointer.x - gap - size.width, y: fitsBelow ? pointer.y + gap : pointer.y - gap - size.height,
            width: size.width, height: size.height
        ).kept(inside: canvas)
    }

    /// Over the top-left corner of a rectangle, or inside of it when there is no room above.
    public func drawLabel(_ text: String, above rect: CGRect, canvas: CGRect, in context: CGContext) {
        drawLabel(text, in: labelFrame(text, above: rect, canvas: canvas), context: context)
    }

    /// What `drawLabel(_:above:)` covers.
    public func labelFrame(_ text: String, above rect: CGRect, canvas: CGRect) -> CGRect {
        let size = labelSize(text)
        let gap = 8 * scale
        let fitsAbove = rect.minY - gap - size.height >= canvas.minY
        let center = CGPoint(
            x: rect.minX + size.width / 2 + (fitsAbove ? 0 : gap),
            y: fitsAbove ? rect.minY - gap - size.height / 2 : rect.minY + gap + size.height / 2
        )
        return labelFrame(text, center: center, canvas: canvas, avoiding: [])
    }

    private func labelFrame(_ text: String, center: CGPoint, canvas: CGRect, avoiding taken: [CGRect]) -> CGRect {
        let size = labelSize(text)
        var frame = CGRect(
            x: center.x - size.width / 2, y: center.y - size.height / 2,
            width: size.width, height: size.height
        )
        while let other = taken.first(where: { $0.intersects(frame) }) { frame.origin.y = other.maxY + 2 * scale }
        return frame.kept(inside: canvas)
    }

    private func drawPill(_ frame: CGRect, in context: CGContext) {
        context.setFillColor(LayerColor.black.cgColor.copy(alpha: 0.86) ?? LayerColor.black.cgColor)
        context.addPath(roundedPath(frame, radius: frame.height / 2))
        context.fillPath()
    }

    private func drawLabel(_ text: String, in frame: CGRect, context: CGContext) {
        drawPill(frame, in: context)
        textLine(text, size: 11 * scale, color: .white).draw(center: CGPoint(x: frame.midX, y: frame.midY), in: context)
    }

    // MARK: - Backdrop

    private func frame(
        _ content: CGImage, of image: CGImage, document: ShotDocument, wallpaper: CGImage?
    ) -> CGImage? {
        let backdrop = document.backdrop
        let layout = layout(imageWidth: image.width, imageHeight: image.height, document: document)
        guard let context = makeContext(
            width: Int(layout.canvas.width), height: Int(layout.canvas.height), like: content
        ) else { return nil }
        // The colour comes from the capture itself, so adding an arrow never changes the backdrop.
        fill(CGRect(origin: .zero, size: layout.canvas), with: backdrop, source: image, wallpaper: wallpaper, in: context)

        let target = layout.content
        context.saveGState()
        if backdrop.fill != .transparent { setShadow(backdrop.shadow, in: context) }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        if roundsCorners {
            context.addPath(roundedPath(target, radius: layout.cornerRadius))
            context.clip()
        }
        drawImage(content, in: target, context: context)
        context.endTransparencyLayer()
        context.restoreGState()
        return context.makeImage()
    }

    /// The backdrop by itself, with the shadow of a picture that moves and is drawn over it later. `source` gives its colour.
    func plate(for layout: Layout, backdrop: Backdrop, source: CGImage, wallpaper: CGImage?) -> CGImage? {
        guard let context = makeContext(width: Int(layout.canvas.width), height: Int(layout.canvas.height), like: source) else { return nil }
        let bounds = CGRect(origin: .zero, size: layout.canvas)
        let outline = roundedPath(layout.content, radius: layout.cornerRadius)
        fill(bounds, with: backdrop, source: source, wallpaper: wallpaper, in: context)
        context.saveGState()
        setShadow(backdrop.shadow, in: context)
        context.addPath(outline)
        context.fillPath()
        context.restoreGState()
        // What cast the shadow would shine through the soft edge of the corners.
        context.addPath(outline)
        context.clip()
        fill(bounds, with: backdrop, source: source, wallpaper: wallpaper, in: context)
        return context.makeImage()
    }

    /// Shadow offsets ignore the current transform, so a negative height points down.
    private func setShadow(_ strength: CGFloat, in context: CGContext) {
        context.setShadow(
            offset: CGSize(width: 0, height: -10 * scale), blur: 30 * scale, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.8 * strength)
        )
    }

    private func fill(
        _ bounds: CGRect, with backdrop: Backdrop, source: CGImage,
        wallpaper: CGImage?, in context: CGContext
    ) {
        switch backdrop.fill {
        case .none, .transparent:
            return
        case .wallpaper, .blurredWallpaper:
            guard let wallpaper else {
                fill(bounds, with: Backdrop(fill: .windowColor), source: source, wallpaper: nil, in: context)
                return
            }
            let image = backdrop.fill == .blurredWallpaper ? Self.blurred(wallpaper) ?? wallpaper : wallpaper
            let ratio = max(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * ratio, height: CGFloat(image.height) * ratio)
            context.saveGState()
            context.clip(to: bounds)
            drawImage(image, in: CGRect(
                x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                width: size.width, height: size.height
            ), context: context)
            context.restoreGState()
        case .gradient:
            guard let gradient = CGGradient(colorsSpace: nil, colors: backdrop.gradient.colors as CFArray, locations: nil) else { return }
            context.saveGState()
            context.clip(to: bounds)
            context.drawLinearGradient(gradient, start: bounds.origin, end: CGPoint(x: bounds.maxX, y: bounds.maxY), options: [])
            context.restoreGState()
        case .windowColor:
            context.setFillColor(Self.accentColor(of: source))
            context.fill(bounds)
        }
    }

    private static let blurContext = CIContext()

    /// Blurs a small copy, which looks the same once stretched and is fast enough to follow a slider.
    private static func blurred(_ image: CGImage) -> CGImage? {
        let ratio = min(1, 480 / CGFloat(max(image.width, image.height)))
        let input = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: ratio, y: ratio))
        let extent = input.extent.integral
        return blurContext.createCGImage(
            input.clampedToExtent().applyingGaussianBlur(sigma: 8).cropped(to: extent), from: extent
        )
    }

    /// The most common saturated colour of a capture, softened, or a neutral that suits its brightness.
    static func accentColor(of image: CGImage) -> CGColor {
        let neutralLight = CGColor(srgbRed: 0.88, green: 0.89, blue: 0.92, alpha: 1)
        let side = 48
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return neutralLight }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let small = context.makeImage(), let buffer = PixelBuffer(small) else { return neutralLight }

        var brightness = 0
        var buckets: [Int: (count: Int, red: Int, green: Int, blue: Int)] = [:]
        for index in stride(from: 0, to: buffer.bytes.count, by: 4) {
            let red = Int(buffer.bytes[index])
            let green = Int(buffer.bytes[index + 1])
            let blue = Int(buffer.bytes[index + 2])
            brightness += max(red, green, blue)
            guard max(red, green, blue) - min(red, green, blue) > 40 else { continue }
            let key = (red / 48) << 8 | (green / 48) << 4 | (blue / 48)
            let current = buckets[key] ?? (0, 0, 0, 0)
            buckets[key] = (current.count + 1, current.red + red, current.green + green, current.blue + blue)
        }
        let isDark = brightness / (side * side) < 110
        guard let main = buckets.values.max(by: { $0.count < $1.count }), main.count > side * side / 100 else {
            return isDark ? CGColor(srgbRed: 0.24, green: 0.25, blue: 0.28, alpha: 1) : neutralLight
        }
        let target: CGFloat = isDark ? 0.16 : 0.95
        func soften(_ sum: Int) -> CGFloat {
            let channel = CGFloat(sum) / CGFloat(main.count) / 255
            return channel * 0.4 + target * 0.6
        }
        return CGColor(srgbRed: soften(main.red), green: soften(main.green), blue: soften(main.blue), alpha: 1)
    }

    // MARK: - Drawing helpers

    /// A context with a top-left origin, matching how layers store their coordinates.
    func makeContext(width: Int, height: Int, like image: CGImage) -> CGContext? {
        let imageSpace = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard width > 0, height > 0, let space = imageSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        return context
    }

    func drawImage(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private func roundedPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let limit = min(rect.width, rect.height) / 2
        let radius = max(0, min(radius, limit))
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    public static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            path.addLine(to: points.last ?? first)
            return path
        }
        for index in 1 ..< points.count - 1 {
            let next = points[index + 1]
            let middle = CGPoint(x: (points[index].x + next.x) / 2, y: (points[index].y + next.y) / 2)
            path.addQuadCurve(to: middle, control: points[index])
        }
        path.addLine(to: points[points.count - 1])
        return path
    }
}
