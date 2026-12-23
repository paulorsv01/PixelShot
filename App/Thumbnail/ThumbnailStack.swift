import AppKit
import Observation
import PixelKit
import SwiftUI

/// The captures waiting in the corner of the screen, newest at the top.
@Observable
final class ThumbnailStack {
    struct Item: Identifiable {
        let id: UUID
        let image: CGImage
        /// How long a recording is. Nil for pictures.
        let length: String?
        /// Nil when the thumbnail stays until it is closed.
        let lifetime: TimeInterval?
        var remaining: TimeInterval
        /// How far a movement took it from its place, towards the edge of the screen.
        var offset: CGFloat = 0
    }

    private(set) var items: [Item] = []
    var hoveredID: UUID?
    private static let limit = 4

    func add(_ id: UUID, image: CGImage, length: String? = nil, lifetime: TimeInterval?) {
        items.removeAll { $0.id == id }
        items.insert(Item(id: id, image: image, length: length, lifetime: lifetime, remaining: lifetime ?? 0), at: 0)
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        if hoveredID == id { hoveredID = nil }
    }

    func slide(_ id: UUID, to offset: CGFloat) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].offset != offset else { return }
        items[index].offset = offset
    }

    /// Counts down every thumbnail except the one under the pointer or in the hand.
    func advance(by interval: TimeInterval) {
        for index in items.indices where items[index].lifetime != nil && items[index].id != hoveredID && items[index].offset == 0 {
            items[index].remaining -= interval
        }
        items.removeAll { $0.lifetime != nil && $0.remaining <= 0 }
    }
}

struct ThumbnailActions {
    var copy: (UUID) -> Void
    var save: (UUID) -> Void
    var edit: (UUID) -> Void
    var pin: (UUID) -> Void
    var copyText: (UUID) -> Void
    var handOff: (UUID) -> Void
    var compare: (UUID) -> Void
    var dragFile: (UUID) -> URL?
}

/// Owns the corner panel. It exists only while there is something in it.
final class ThumbnailController {
    let stack = ThumbnailStack()
    private let preferences: Preferences
    private let actions: ThumbnailActions
    private var panel: ThumbnailPanel?
    private var countdown: Task<Void, Never>?

    init(preferences: Preferences, actions: ThumbnailActions) {
        self.preferences = preferences
        self.actions = actions
    }

    /// Left out of captures, so taking two in a row never shows the first one in the second.
    var windowIDs: [CGWindowID] { panel.map { [CGWindowID($0.windowNumber)] } ?? [] }

    func show(_ record: ShotRecord, image: CGImage, on screen: NSScreen?) {
        guard preferences.thumbnailTime != .hidden else { return }
        stack.add(record.id, image: image, length: record.length, lifetime: preferences.thumbnailTime.seconds)
        let panel = panel ?? ThumbnailPanel(stack: stack, actions: actions)
        self.panel = panel
        place(panel, on: screen ?? NSScreen.main)
        panel.orderFrontRegardless()
        startCountdown()
    }

    func setHidden(_ isHidden: Bool) {
        isHidden ? panel?.orderOut(nil) : panel?.orderFrontRegardless()
    }

    private func place(_ panel: ThumbnailPanel, on screen: NSScreen?) {
        panel.edge = preferences.thumbnailCorner == .left ? -1 : 1
        guard let area = screen?.visibleFrame else { return }
        let size = CGSize(width: ThumbnailStackView.width, height: min(area.height, 720))
        let x = preferences.thumbnailCorner == .left ? area.minX : area.maxX - size.width
        panel.setFrame(CGRect(origin: CGPoint(x: x, y: area.minY), size: size), display: true)
    }

    private func startCountdown() {
        guard countdown == nil else { return }
        countdown = Task { [weak self] in
            let clock = ContinuousClock()
            var last = clock.now
            while !Task.isCancelled {
                // The ones that stay until they are closed have no line that moves, and may be there for days.
                let isCounting = self?.stack.items.contains { $0.lifetime != nil } == true
                try? await Task.sleep(for: isCounting ? .milliseconds(100) : .seconds(1))
                guard let self else { return }
                let now = clock.now
                // Nothing expires while the stage hides the thumbnails.
                if panel?.isVisible == true { stack.advance(by: (now - last) / .seconds(1)) }
                last = now
                if stack.items.isEmpty { break }
            }
            guard let self, !Task.isCancelled else { return }
            countdown = nil
            panel?.orderOut(nil)
            panel = nil
        }
    }
}

struct ThumbnailStackView: View {
    static let card = CGSize(width: 200, height: 126)
    static let width = card.width + Space.l * 2
    let stack: ThumbnailStack
    let actions: ThumbnailActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Space.m) {
            Spacer(minLength: 0)
            ForEach(stack.items) { item in
                ThumbnailCard(item: item, stack: stack, actions: actions)
                    .transition(transition(of: item))
            }
        }
        .padding(Space.l)
        .frame(width: Self.width)
        .animation(.snappy(duration: 0.3, extraBounce: 0.1), value: stack.items.map(\.id))
    }

    private func transition(of item: ThumbnailStack.Item) -> AnyTransition {
        guard item.offset != 0 else { return .scale(scale: 0.85, anchor: .bottom).combined(with: .opacity) }
        // Thrown away, so it leaves the way it was going.
        return reduceMotion ? .opacity : .offset(x: item.offset < 0 ? -Self.width : Self.width)
    }

    /// Which of the thumbnails is at a point of the window. The last one is at the bottom, where the points start.
    static func position(at point: CGPoint, of count: Int) -> Int? {
        let x = point.x - Space.l, y = point.y - Space.l, step = card.height + Space.m
        guard x >= 0, x < card.width, y >= 0, y.truncatingRemainder(dividingBy: step) < card.height else { return nil }
        let position = count - 1 - Int(y / step)
        return position >= 0 ? position : nil
    }
}

private struct ThumbnailCard: View {
    let item: ThumbnailStack.Item
    let stack: ThumbnailStack
    let actions: ThumbnailActions
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isHovered: Bool { stack.hoveredID == item.id && item.offset == 0 }

    var body: some View {
        Color(white: 0.1)
            .overlay { picture.blur(radius: isHovered ? 6 : 0) }
            .frame(width: ThumbnailStackView.card.width, height: ThumbnailStackView.card.height)
            .overlay(alignment: .bottomTrailing) {
                if let length = item.length, !isHovered { LengthBadge(length: length).padding(Space.s) }
            }
            .overlay { if isHovered { controls.transition(.opacity) } }
            .animation(.smooth(duration: 0.15), value: isHovered)
            .overlay(alignment: .bottomLeading) { countdown }
            .clipShape(.rect(cornerRadius: Radius.card))
            .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(.white.opacity(0.35)) }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            .contentShape(.rect(cornerRadius: Radius.card))
            .onHover { stack.hoveredID = $0 ? item.id : (stack.hoveredID == item.id ? nil : stack.hoveredID) }
            .onTapGesture(count: 2) { actions.edit(item.id) }
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") { actions.copy(item.id) }
                if item.length == nil { Button("Copy Text", systemImage: "text.viewfinder") { actions.copyText(item.id) } }
                Button("Copy for an Agent", systemImage: "terminal") { actions.handOff(item.id) }
                if item.length == nil { Button("Compare with Previous", systemImage: "square.split.2x1") { actions.compare(item.id) } }
                Divider()
                Button("Save", systemImage: "square.and.arrow.down") { actions.save(item.id) }
                Button("Pin", systemImage: "pin") { actions.pin(item.id) }
                Button(item.length == nil ? "Edit" : "Trim", systemImage: item.length == nil ? "pencil" : "scissors") { actions.edit(item.id) }
            }
            .onDrag {
                actions.dragFile(item.id).flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
            } preview: { picture.frame(width: 160, height: 100).clipShape(.rect(cornerRadius: 10)) }
            .offset(x: item.offset)
            .opacity(1 - 0.5 * min(1, abs(item.offset) / ThumbnailStackView.card.width))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(item.length == nil ? "Screenshot" : "Recording")
    }

    private var picture: some View {
        let isSmall = item.image.width < 400 && item.image.height < 252
        return Image(decorative: item.image, scale: 1)
            .resizable()
            .aspectRatio(contentMode: isSmall ? .fit : .fill)
    }

    private var controls: some View {
        ZStack {
            // The capture stays recognizable under the buttons.
            Color.black.opacity(reduceTransparency ? 0.85 : 0.4)
            VStack(spacing: Space.s) {
                Button { actions.copy(item.id) } label: { Text("Copy").frame(width: 48) }
                    .buttonStyle(GlassButtonStyle(tint: .accentColor, height: 30))
                    .pointerOnly()
                Button { actions.save(item.id) } label: { Text("Save").frame(width: 48) }
                    .buttonStyle(GlassButtonStyle(height: 30))
                    .pointerOnly()
            }
            corner("Close", "xmark", .topLeading) { stack.remove(item.id) }
            corner("Pin", "pin", .topTrailing) { actions.pin(item.id) }
            corner(item.length == nil ? "Edit" : "Trim", item.length == nil ? "pencil" : "scissors", .bottomLeading) {
                actions.edit(item.id)
            }
            corner("Copy for an Agent", "terminal", .bottomTrailing) { actions.handOff(item.id) }
        }
        .environment(\.colorScheme, .dark)
        // The panel never takes the keyboard, and controls in such windows look disabled by default.
        .environment(\.appearsActive, true)
    }

    private func corner(
        _ title: LocalizedStringKey, _ symbol: String, _ alignment: Alignment, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            // The circles only come out the same with the same room for each symbol.
            Image(systemName: symbol).frame(width: 14, height: 14).accessibilityLabel(title)
        }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .pointerOnly()
            .help(title)
            .padding(Space.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    @ViewBuilder private var countdown: some View {
        if let lifetime = item.lifetime {
            Rectangle().fill(Color.accentColor).frame(width: ThumbnailStackView.card.width * item.remaining / lifetime, height: 3)
        }
    }
}
