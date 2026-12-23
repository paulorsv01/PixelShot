import AppKit
import PixelKit

/// Types right on the picture. Works in image pixels like everything drawn there, so the words break in the same
/// places and don't move when the typing ends.
final class LayerWriter: NSView, NSTextViewDelegate {
    var onChange: ((String) -> Void)?
    var onFinish: (() -> Void)?
    /// False when something else already draws what is typed. Then only the insertion point is seen.
    var showsWords = true
    private let textView: TextView
    /// Owns the layout manager and the container. The text view doesn't promise to keep it.
    private let storage: NSTextStorage

    init(_ string: String) {
        storage = NSTextStorage(string: string)
        let manager = NSLayoutManager()
        manager.usesFontLeading = false
        let container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        textView = TextView(frame: .zero, textContainer: container)
        super.init(frame: .zero)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.delegate = self
        textView.setAccessibilityLabel(String(localized: "Text on the screenshot"))
        textView.finish = { [weak self] in self?.onFinish?() }
        addSubview(textView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    override var isFlipped: Bool { true }

    var hasKeyboard: Bool { window?.firstResponder === textView }

    func takeKeyboard() {
        window?.makeFirstResponder(textView)
        textView.selectAll(nil)
    }

    /// `origin` is in points of the view this one is in, and everything else in image pixels.
    func show(_ area: WritingArea, at origin: CGPoint, scale: CGFloat) {
        let font = area.font as NSFont
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = area.lineHeight
        paragraph.maximumLineHeight = area.lineHeight
        let ink = NSColor(cgColor: area.color.cgColor) ?? .labelColor
        let color = showsWords ? ink : .clear
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        // Only when something changed, because it would end an accent that is waiting for its letter.
        if textView.font != font || textView.textColor != color {
            textView.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: textView.string.utf16.count))
        }
        textView.typingAttributes = attributes
        textView.insertionPointColor = ink
        textView.textContainer?.size = CGSize(width: area.width ?? 1_000_000, height: 1_000_000)

        // Room for the insertion point after the last letter.
        let size = CGSize(width: max(area.frame.width, area.width ?? 0) + font.pointSize / 2, height: area.frame.height)
        frame = CGRect(x: origin.x, y: origin.y, width: size.width / scale, height: size.height / scale)
        setBoundsSize(size)
        textView.minSize = size
        textView.maxSize = size
        textView.frame = CGRect(origin: .zero, size: size)
    }

    func textDidChange(_: Notification) { onChange?(textView.string) }

    func textDidEndEditing(_: Notification) { onFinish?() }

    func textView(_: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation) else { return false }
        onFinish?()
        return true
    }

    private final class TextView: NSTextView {
        var finish: (() -> Void)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if window?.firstResponder === self, event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "\r" {
                finish?()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}
