import AppKit

/// Shows a picture that can be zoomed, as large as it fits until somebody zooms.
final class PictureScrollView: NSScrollView {
    private let canvas: NSView
    private var fitsAutomatically = true

    init(canvas: NSView, topInset: CGFloat = 0, bottomInset: CGFloat = 0) {
        self.canvas = canvas
        super.init(frame: .zero)
        contentView = CenteringClipView()
        documentView = canvas
        backgroundColor = .underPageBackgroundColor
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        additionalSafeAreaInsets.top = topInset
        additionalSafeAreaInsets.bottom = bottomInset
        allowsMagnification = true
        minMagnification = 0.05
        maxMagnification = 16
        NotificationCenter.default.addObserver(
            self, selector: #selector(userZoomed), name: NSScrollView.didEndLiveMagnifyNotification, object: self
        )
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

    @objc private func userZoomed() { fitsAutomatically = false }

    override func layout() {
        super.layout()
        fitIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.initialFirstResponder = canvas
        window?.makeFirstResponder(canvas)
    }

    /// The image fits between the bars around it, and slides under them when zoomed in.
    func fitIfNeeded() {
        let margin: CGFloat = 24
        let width = bounds.width - contentInsets.left - contentInsets.right - margin * 2
        let height = bounds.height - contentInsets.top - contentInsets.bottom - margin * 2
        guard fitsAutomatically, canvas.frame.width > 0, width > 50, height > 50 else { return }
        // A long scrolling capture would be unreadable if it had to fit from top to bottom.
        let isTall = canvas.frame.height > canvas.frame.width * 3
        let fitWidth = width / canvas.frame.width
        let fit = min(1, isTall ? fitWidth : min(fitWidth, height / canvas.frame.height))
        if abs(magnification - fit) > 0.001 { magnification = fit }
    }
}

/// Keeps the image in the middle of the uncovered area while it is smaller than that area.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let documentView else { return rect }
        let insets = contentInsets
        let width = rect.width - insets.left - insets.right
        let height = rect.height - insets.top - insets.bottom
        if width > documentView.frame.width { rect.origin.x = documentView.frame.midX - width / 2 - insets.left }
        if height > documentView.frame.height { rect.origin.y = documentView.frame.midY - height / 2 - insets.top }
        return rect
    }
}
