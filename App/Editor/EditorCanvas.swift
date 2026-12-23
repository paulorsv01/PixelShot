import AppKit
import Carbon.HIToolbox
import PixelKit
import SwiftUI
import UniformTypeIdentifiers

/// The zoomable drawing area of the editor.
struct EditorCanvas: NSViewRepresentable {
    let session: EditorSession

    func makeNSView(context _: Context) -> PictureScrollView {
        let canvas = EditorCanvasView(session: session)
        // Room for the bar with the drag handle, which floats over the bottom edge.
        let view = PictureScrollView(canvas: canvas, bottomInset: 60)
        canvas.onResize = { [weak view] in view?.fitIfNeeded() }
        return view
    }

    func updateNSView(_: PictureScrollView, context _: Context) {}
}

final class EditorCanvasView: NSView {
    var onResize: (() -> Void)?
    private let session: EditorSession
    private var model: EditorModel { session.model }
    private var scale: CGFloat { model.renderer.scale }
    private var writer: LayerWriter?
    /// The picture under the layers, with those that were put on it. Everything is placed by the document it was drawn for, so that nothing comes apart while
    /// the next one is being drawn.
    private var base: (key: BaseKey, image: CGImage)?
    private var drawing: Task<Void, Never>?
    /// Where the menu for adding a picture was opened.
    private var placeForPicture: CGPoint?

    /// Everything the picture under the layers depends on.
    private struct BaseKey: Equatable {
        let document: ShotDocument
        let hasWallpaper: Bool
    }

    init(session: EditorSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        registerForDraggedTypes([.fileURL, .png, .tiff])
        refresh()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private func refresh() {
        withObservationTracking {
            _ = (model.document, model.selection, model.selectionArea, model.attachingID, model.editingID, model.tool, session.wallpaper)
            _ = (model.suggestions, model.privacy?.hoveredID, Accent.current)
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func update() {
        updateBase()
        let size = layout.canvas
        let frame = CGSize(width: size.width / scale, height: size.height / scale)
        if self.frame.size != frame {
            setFrameSize(frame)
            onResize?()
        }
        updateWriter()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: - Drawing

    private var isCropping: Bool { model.tool == .crop }

    /// While cropping, the whole capture is visible and the backdrop steps aside.
    private var visibleDocument: ShotDocument {
        var document = model.document
        document.layers = document.pictures
        if isCropping {
            document.crop = nil
            document.backdrop.fill = .none
        }
        return document
    }

    /// What is on the screen now.
    private var drawnDocument: ShotDocument { base?.key.document ?? visibleDocument }

    private var layout: ShotRenderer.Layout {
        model.renderer.layout(imageWidth: model.image.width, imageHeight: model.image.height, document: drawnDocument)
    }

    /// From image pixels to pixels of the finished picture.
    private var offset: CGPoint {
        let crop = drawnDocument.crop
        return CGPoint(x: layout.content.minX - CGFloat(crop?.x ?? 0), y: layout.content.minY - CGFloat(crop?.y ?? 0))
    }

    /// The shadow of a backdrop takes up to half a second on a large capture. That one is drawn away from the main actor, and
    /// the steps of a slider that come meanwhile are left out.
    private func updateBase() {
        let key = BaseKey(document: visibleDocument, hasWallpaper: session.wallpaper != nil)
        guard base?.key != key else { return }
        guard base != nil, key.document.backdrop.fill != .none else {
            base = model.renderer.render(model.image, document: key.document, wallpaper: session.wallpaper).map { (key, $0) }
            return
        }
        guard drawing == nil else { return }
        drawing = Task { [weak self, renderer = model.renderer, image = model.image, wallpaper = session.wallpaper] in
            let picture = await Self.render(image, document: key.document, wallpaper: wallpaper, by: renderer)
            guard let self else { return }
            drawing = nil
            guard let picture else { return }
            base = (key, picture)
            update()
        }
    }

    @concurrent private static func render(
        _ image: CGImage, document: ShotDocument, wallpaper: CGImage?, by renderer: ShotRenderer
    ) async -> CGImage? {
        renderer.render(image, document: document, wallpaper: wallpaper)
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let base = base?.image else { return }
        if drawnDocument.backdrop.fill == .transparent { drawCheckerboard(context) }
        context.saveGState()
        context.scaleBy(x: 1 / scale, y: 1 / scale)
        context.saveGState()
        context.translateBy(x: 0, y: layout.canvas.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(base, in: CGRect(origin: .zero, size: layout.canvas))
        context.restoreGState()

        context.saveGState()
        let radius = layout.cornerRadius
        context.addPath(CGPath(roundedRect: layout.content, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.translateBy(x: offset.x, y: offset.y)
        let layers = model.document.layers
        let background = model.document.needsPixels ? model.pixels : nil
        model.renderer.drawLayers(
            layers, ruler: model.document.ruler, canvas: model.canvas, over: background, writing: model.editingID, in: context
        )
        context.restoreGState()

        context.translateBy(x: offset.x, y: offset.y)
        if isCropping { drawCrop(context) }
        if model.tool == .redaction { drawSuggestions(context) }
        drawSelection(context)
        context.restoreGState()
    }

    /// One screen point, whatever the zoom.
    private var hairline: CGFloat { scale / max(enclosingScrollView?.magnification ?? 1, 0.05) }

    private func drawSelection(_ context: CGContext) {
        let unit = hairline
        func outline(_ layer: Layer, distance: CGFloat) {
            let frame = layer.frame(renderer: model.renderer, canvas: model.canvas).insetBy(dx: -distance * unit, dy: -distance * unit)
            context.addPath(CGPath(roundedRect: frame, cornerWidth: 3 * unit, cornerHeight: 3 * unit, transform: nil))
            context.strokePath()
        }
        context.setStrokeColor(Accent.current.cgColor)
        context.setLineWidth(1.5 * unit)
        let layers = model.selectedLayers
        let handles = layers.count == 1 ? layers[0].handles(renderer: model.renderer) : []
        // The corners or the ends already show where a shape is.
        for layer in layers where handles.count < 2 { outline(layer, distance: 4) }
        for (index, handle) in handles.enumerated() {
            let circle = CGRect(x: handle.x - 5 * unit, y: handle.y - 5 * unit, width: 10 * unit, height: 10 * unit)
                .offsetBy(dx: handles.count == 1 ? 4 * unit : 0, dy: 0)
            // What bends an arrow is no end of it.
            let isMiddle = index == 2 && handles.count == 3
            context.setFillColor(isMiddle ? LayerColor.white.cgColor : Accent.current.cgColor)
            context.fillEllipse(in: circle)
            context.setStrokeColor(LayerColor.black.cgColor)
            context.strokeEllipse(in: circle)
        }
        if let target = model.document.layers.first(where: { $0.id == model.attachingID }) {
            context.setStrokeColor(Accent.current.cgColor)
            context.setLineWidth(2.5 * unit)
            outline(target, distance: 5)
        }
        if let area = model.selectionArea {
            context.setFillColor(Accent.current.cgColor.copy(alpha: 0.12) ?? Accent.current.cgColor)
            context.fill(area)
            context.setStrokeColor(Accent.current.cgColor)
            context.setLineWidth(unit)
            context.stroke(area)
        }
    }

    /// Dashed, because nothing is covered yet. What won't be covered with the rest is fainter.
    private func drawSuggestions(_ context: CGContext) {
        let unit = hairline
        for suggestion in model.suggestions {
            let isHovered = model.privacy?.hoveredID == suggestion.id
            for rect in suggestion.item.rects {
                let frame = model.cover(for: rect)
                let path = CGPath(roundedRect: frame, cornerWidth: 3 * unit, cornerHeight: 3 * unit, transform: nil)
                context.saveGState()
                context.setAlpha(suggestion.isChosen || isHovered ? 1 : 0.55)
                context.addPath(path)
                context.setFillColor(Accent.current.cgColor.copy(alpha: isHovered ? 0.35 : 0.14) ?? Accent.current.cgColor)
                context.fillPath()
                // The dark line keeps the bright one visible on a white page.
                context.addPath(path)
                context.setStrokeColor(LayerColor.black.cgColor)
                context.setLineWidth(1.5 * unit)
                context.strokePath()
                context.addPath(path)
                context.setStrokeColor(Accent.current.cgColor)
                context.setLineDash(phase: 0, lengths: [4 * unit, 3 * unit])
                context.strokePath()
                context.restoreGState()
            }
        }
    }

    private func drawCrop(_ context: CGContext) {
        guard let crop = model.document.crop?.cgRect else { return }
        let path = CGMutablePath()
        path.addRect(model.canvas)
        path.addRect(crop)
        context.addPath(path)
        context.setFillColor(CGColor(gray: 0, alpha: 0.55))
        context.fillPath(using: .evenOdd)
        context.setStrokeColor(Accent.current.cgColor)
        context.setLineWidth(1.5 * hairline)
        context.stroke(crop)
    }

    private func drawCheckerboard(_ context: CGContext) {
        let side: CGFloat = 10
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        context.setFillColor(CGColor(gray: 0.82, alpha: 1))
        for row in 0 ... Int(bounds.height / side) {
            for column in stride(from: row % 2, through: Int(bounds.width / side), by: 2) {
                context.fill(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side))
            }
        }
    }

    // MARK: - Pointer

    private func location(_ event: NSEvent) -> CGPoint {
        imagePoint(convert(event.locationInWindow, from: nil))
    }

    private func imagePoint(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * scale - offset.x, y: point.y * scale - offset.y) }

    override func mouseDown(with event: NSEvent) {
        // The click that ends a text only does that, and the pointer is free to pick what comes next.
        let wasWriting = model.editingID != nil
        window?.makeFirstResponder(self)
        if wasWriting { finishWriting() }
        let point = location(event)
        if event.clickCount == 2, model.tool == .select { return write(at: point) }
        model.begin(at: point, extending: event.modifierFlags.contains(.shift))
    }

    /// On a layer, its text or its note. Anywhere else, a new text.
    private func write(at point: CGPoint) {
        guard let layer = model.layer(at: point) else { return model.writeText(at: point) }
        model.write(layer.id)
    }

    override func mouseDragged(with event: NSEvent) {
        model.drag(
            to: location(event), constrained: event.modifierFlags.contains(.shift),
            attaching: !event.modifierFlags.contains(.command)
        )
        autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) { model.end(constrained: event.modifierFlags.contains(.shift)) }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isCropping else { return nil }
        if model.editingID != nil { finishWriting() }
        guard let layer = model.layer(at: location(event)) else { return menuForPictures(at: location(event)) }
        if !model.selection.contains(layer.id) {
            model.tool = .select
            model.begin(at: location(event))
            model.end()
        }
        let menu = NSMenu()
        // The keys teach the shortcuts, which the canvas handles by itself.
        func add(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = self
            menu.addItem(item)
        }
        if let noteTitle {
            add(noteTitle, #selector(writeOnSelected), "\r", [])
            menu.addItem(.separator())
        }
        add(String(localized: "Duplicate"), #selector(duplicateSelected), "d")
        add(String(localized: "Bring to Front"), #selector(bringSelectedToFront), "]")
        add(String(localized: "Send to Back"), #selector(sendSelectedToBack), "[")
        menu.addItem(.separator())
        add(String(localized: "Delete"), #selector(deleteSelected), "\u{8}", [])
        return menu
    }

    private func menuForPictures(at point: CGPoint) -> NSMenu {
        placeForPicture = point
        let menu = NSMenu()
        menu.autoenablesItems = false
        let paste = NSMenuItem(title: String(localized: "Paste Picture"), action: #selector(pasteHere), keyEquivalent: "v")
        paste.isEnabled = NSPasteboard.general.canReadObject(forClasses: [NSImage.self])
        let choose = NSMenuItem(title: String(localized: "Add Picture…"), action: #selector(choosePicture), keyEquivalent: "")
        for item in [paste, choose] {
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func pasteHere() { paste(from: .general, at: placeForPicture) }

    @objc private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard let image = ImageFile.decode(data) else { throw ImageFileError.unreadable(url) }
            try model.paste(image, scale: ImageFile.scale(of: data), at: placeForPicture)
        } catch {
            presentError(error)
        }
    }

    @discardableResult
    private func paste(from pasteboard: NSPasteboard, at point: CGPoint?) -> Bool {
        guard !isCropping, let picture = pasteboard.picture else { return false }
        do { try model.paste(picture.image, scale: picture.scale, at: point) } catch { presentError(error) }
        return true
    }

    // MARK: - Dropping

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]
        let pasteboard = sender.draggingPasteboard
        // The picture of this window can be dragged out, and letting go of it halfway is no wish to have it twice.
        let isOwn = sender.draggingSource != nil
        let hasPicture = pasteboard.availableType(from: [.png, .tiff]) != nil || pasteboard.canReadObject(forClasses: [NSURL.self], options: options)
        return !isOwn && !isCropping && hasPicture ? .copy : []
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)
        return paste(from: sender.draggingPasteboard, at: imagePoint(point))
    }

    @objc private func writeOnSelected() { model.selected.map { model.write($0.id) } }
    @objc private func duplicateSelected() { model.duplicateSelected() }
    @objc private func bringSelectedToFront() { model.arrangeSelected(inFront: true) }
    @objc private func sendSelectedToBack() { model.arrangeSelected(inFront: false) }
    @objc private func deleteSelected() { model.deleteSelected() }

    private var noteTitle: String? {
        guard let selected = model.selected else { return nil }
        if case .text = selected.content { return String(localized: "Edit Text") }
        guard selected.takesNote else { return nil }
        return selected.label == nil ? String(localized: "Add Note") : String(localized: "Edit Note")
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: model.tool == .select ? .arrow : model.tool == .text ? .iBeam : .crosshair)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let step = event.modifierFlags.contains(.shift) ? 10 : 1
        switch Int(event.keyCode) {
        case kVK_Delete, kVK_ForwardDelete: model.deleteSelected()
        case kVK_Escape: model.selection.isEmpty ? (model.tool = .select) : model.clearSelection()
        case kVK_LeftArrow: model.nudgeSelected(dx: -step, dy: 0)
        case kVK_RightArrow: model.nudgeSelected(dx: step, dy: 0)
        case kVK_UpArrow: model.nudgeSelected(dx: 0, dy: -step)
        case kVK_DownArrow: model.nudgeSelected(dx: 0, dy: step)
        case kVK_Return where isCropping: model.tool = .select
        case kVK_Return where model.tool == .redaction && model.selection.isEmpty:
            model.cover(model.suggestions.filter(\.isChosen))
        case kVK_Return: model.selected.map { model.write($0.id) }
        default:
            let key = event.charactersIgnoringModifiers?.lowercased().first
            if event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
                if let tool = EditorModel.Tool.allCases.first(where: { $0.key == key }) { return model.tool = tool }
                if key == "b" { return session.toggleBackdrop() }
            }
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // While typing, these belong to the text field.
        guard window?.firstResponder === self, event.modifierFlags.contains(.command) else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "z": event.modifierFlags.contains(.shift) ? model.redo() : model.undo()
        case "c": session.copy()
        case "v": paste(from: .general, at: nil)
        case "s": event.modifierFlags.contains(.shift) ? session.saveAs() : session.save()
        case "a": model.selectAll()
        case "d": model.duplicateSelected()
        case "]": model.arrangeSelected(inFront: true)
        case "[": model.arrangeSelected(inFront: false)
        case "=", "+": zoom(by: 1.25)
        case "-": zoom(by: 0.8)
        case "0": enclosingScrollView?.animator().magnification = 1
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    private func zoom(by factor: CGFloat) {
        guard let scrollView = enclosingScrollView else { return }
        scrollView.animator().magnification = scrollView.magnification * factor
    }

    // MARK: - Text

    private func updateWriter() {
        guard let area = model.writingArea else {
            guard let writer else { return }
            self.writer = nil
            let hadKeyboard = writer.hasKeyboard
            writer.removeFromSuperview()
            if hadKeyboard { window?.makeFirstResponder(self) }
            return
        }
        let origin = CGPoint(x: (area.frame.minX + offset.x) / scale, y: (area.frame.minY + offset.y) / scale)
        if let writer { return writer.show(area, at: origin, scale: scale) }
        let writer = LayerWriter(model.writtenText)
        writer.onChange = { [weak self] string in
            self?.model.updateText(string)
            // Right away, or each new letter would be cut for a moment.
            self?.updateWriter()
        }
        writer.onFinish = { [weak self] in self?.finishWriting() }
        self.writer = writer
        addSubview(writer)
        writer.show(area, at: origin, scale: scale)
        writer.takeKeyboard()
    }

    private func finishWriting() {
        model.endText()
        // Changing the tool would drop the selection, and what was just written is what people adjust next.
        if model.tool != .select { model.tool = .select }
    }
}
