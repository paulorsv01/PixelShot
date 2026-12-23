import PixelKit
import SwiftUI

/// The window that shows what changed between two captures.
struct ComparisonView: View {
    let comparison: Comparison
    let library: ShotLibrary
    let copy: (CGImage) -> Void

    static let minSize = CGSize(width: 760, height: 480)

    var body: some View {
        ComparisonCanvas(comparison: comparison)
            .ignoresSafeArea()
            .overlay(alignment: .top) { sides }
            .safeAreaBar(edge: .bottom) { if !comparison.haveSameSize { sizes } }
            .navigationTitle(String(localized: "Before and After"))
            .navigationSubtitle(summary)
            .toolbar { toolbar }
            .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }

    /// In the title bar a `Text` stays in English whatever the language is.
    private var summary: String {
        guard let changes = comparison.changes else { return String(localized: "Comparing…") }
        return changes.isEmpty ? String(localized: "Nothing changed") : String(localized: "\(changes.count) changes")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var comparison = comparison
        ToolbarItem(placement: .principal) {
            Picker("Layout", selection: $comparison.layout) {
                Text("Slider").tag(Comparison.Layout.slider)
                Text("Side by Side").tag(Comparison.Layout.sideBySide)
            }
            .pickerStyle(.segmented)
            .tint(Color.quietSelection)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: $comparison.marksChanges) {
                Label { Text("Mark Changes") } icon: {
                    Image(systemName: "rectangle.dashed")
                        .foregroundStyle(comparison.marksChanges ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.primary))
                }
            }
            .keyboardShortcut("d")
            .help("Mark what changed (⌘D)")
            Button("Swap", systemImage: "arrow.left.arrow.right") { comparison.swap() }
                .help("Swap before and after")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .confirmationAction) {
            Button("Copy", systemImage: "doc.on.doc") {
                comparison.sideBySide(titles: (String(localized: "Before"), String(localized: "After"))).map(copy)
            }
            .keyboardShortcut("c")
            .help("Copy both in one picture (⌘C)")
        }
    }

    private var sides: some View {
        HStack {
            SidePicker(title: "Before", side: .before, comparison: comparison, library: library)
            Spacer()
            SidePicker(title: "After", side: .after, comparison: comparison, library: library)
        }
        .padding(Space.m)
    }

    private var sizes: some View {
        let (before, after) = (comparison.before.image, comparison.after.image)
        return Text("The sizes differ, \(before.width) × \(before.height) and \(after.width) × \(after.height), so only what both have was compared, from the top left.")
            .font(.callout)
            .padding(.horizontal, Space.l)
            .frame(minHeight: 36)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, Space.m)
    }
}

/// Says which capture is on a side and changes it.
private struct SidePicker: View {
    let title: LocalizedStringKey
    let side: Comparison.Side
    let comparison: Comparison
    let library: ShotLibrary

    private var current: ShotRecord { comparison.picture(side).record }

    var body: some View {
        Menu {
            let choices = library.records.filter { !$0.isRecording && $0.id != comparison.picture(side == .before ? .after : .before).record.id }
            let (alike, others) = (choices.filter(hasSameSize), choices.filter { !hasSameSize($0) })
            // The rest of a long history is easier to find in the history itself.
            Section("Same Size") { ForEach(alike.prefix(12), content: choice) }
            Section("Other Sizes") { ForEach(others.prefix(8), content: choice) }
        } label: {
            HStack(spacing: Space.s) {
                Text(title).fontWeight(.semibold)
                Text(current.createdAt, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.m)
            .frame(height: 30)
            .contentShape(.capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .glassEffect(.regular.interactive(), in: .capsule)
        .fixedSize()
        .help(Text(verbatim: current.title))
    }

    private func hasSameSize(_ record: ShotRecord) -> Bool {
        let other = comparison.picture(side == .before ? .after : .before).record
        return record.pixelWidth == other.pixelWidth && record.pixelHeight == other.pixelHeight
    }

    private func choice(_ record: ShotRecord) -> some View {
        Toggle(isOn: .init(get: { record.id == current.id }, set: { _ in choose(record) })) {
            Text(record.title)
            Text(record.createdAt, format: .relative(presentation: .named))
        }
    }

    private func choose(_ record: ShotRecord) {
        do { try comparison.choose(record, as: side) } catch { NSApp.presentError(error) }
    }
}
