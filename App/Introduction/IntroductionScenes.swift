import AppKit
import SwiftUI

// What the introduction shows above the text. Each scene does what the app does, with the lines it really draws.

/// Captures a window, measures the gap to the phone next to it and records the window, over and over.
struct TourScene: View {
    private enum Phase: CaseIterable {
        case rest, capture, measure, record

        var pointer: CGPoint {
            switch self {
            case .rest: CGPoint(x: 96, y: 60)
            case .capture: CGPoint(x: TourScene.window.maxX, y: TourScene.window.maxY)
            case .measure: CGPoint(x: TourScene.window.maxX + 24, y: 158)
            case .record: CGPoint(x: TourScene.window.midX + 58, y: TourScene.window.maxY + 34)
            }
        }
    }

    private static let window = CGRect(x: 118, y: 76, width: 288, height: 192)
    private static let phone = CGRect(x: 454, y: 62, width: 108, height: 220)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                scene(.capture)
            } else {
                PhaseAnimator(Phase.allCases) { scene($0) } animation: { phase in
                    phase == .rest ? .smooth(duration: 0.6).delay(1.4) : .smooth(duration: 0.9).delay(phase == .capture ? 0.3 : 1.4)
                }
            }
        }
        .frame(width: IntroductionView.size.width, height: 340)
        .accessibilityHidden(true)
    }

    private func scene(_ phase: Phase) -> some View {
        let window = Self.window, phone = Self.phone
        let selection = phase == .rest ? CGRect(origin: window.origin, size: .zero) : window
        return ZStack(alignment: .topLeading) {
            MiniWindow().place(in: window).opacity(phase == .measure ? 0.75 : 1)
            MiniPhone().place(in: phone).opacity(phase == .capture || phase == .record ? 0.35 : 0.9)

            // The selection, which also stays around what is being recorded.
            Rectangle().strokeBorder(Color.accentColor)
                .place(in: selection)
                .opacity(phase == .capture || phase == .record ? 1 : 0)
            Readout("\(Int(window.width)) × \(Int(window.height))")
                .position(x: selection.midX, y: selection.maxY + 24)
                .opacity(phase == .capture ? 1 : 0)

            Gap()
                .stroke(Color.accentColor, lineWidth: 1)
                .frame(width: phase == .measure ? phone.minX - window.maxX : 0, height: 11)
                .position(x: (window.maxX + phone.minX) / 2, y: 150)
                .opacity(phase == .measure ? 1 : 0)
            Readout("\(Int(phone.minX - window.maxX))")
                .position(x: (window.maxX + phone.minX) / 2, y: 122)
                .opacity(phase == .measure ? 1 : 0)
                .scaleEffect(phase == .measure ? 1 : 0.8, anchor: .center)

            RecordingPill()
                .position(x: window.midX, y: window.maxY + 26)
                .opacity(phase == .record ? 1 : 0)
                .offset(y: phase == .record ? 0 : 8)

            Pointer().position(phase.pointer)
        }
    }
}

/// The list in System Settings, and how the app gets into it on this version of macOS.
struct PermissionScene: View {
    private enum Phase: CaseIterable {
        case rest, reach, done
    }

    private static let list = CGRect(x: 158, y: 40, width: 262, height: 136)
    private static let slot = CGPoint(x: 182, y: 153)
    private static let plus = CGPoint(x: 172, y: 192)
    private static let tile = CGPoint(x: 136, y: 262)

    let route: ScreenAccessRoute
    let appName: String
    let isAllowed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if isAllowed || reduceMotion {
                scene(isAllowed ? .done : .rest)
            } else {
                PhaseAnimator(Phase.allCases) { scene($0) } animation: { phase in
                    switch phase {
                    case .rest: .smooth(duration: 0.6).delay(1.8)
                    case .reach: .smooth(duration: 1).delay(0.6)
                    case .done: .snappy(duration: 0.3).delay(route == .choose ? 0.35 : 0)
                    }
                }
            }
        }
        .frame(width: 440, height: route == .drop && !isAllowed ? 300 : 216, alignment: .top)
        .animation(.snappy(duration: 0.3), value: isAllowed)
        .accessibilityHidden(true)
    }

    private func scene(_ phase: Phase) -> some View {
        let isDone = phase == .done
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 6) {
                        ForEach(0 ..< 3, id: \.self) { _ in Circle().fill(.white.opacity(0.22)).frame(width: 8, height: 8) }
                    }
                    .padding(.bottom, 2)
                    ForEach([64, 78, 52, 70, 58], id: \.self) { width in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.16)).frame(width: 14, height: 14)
                            Capsule().fill(.white.opacity(0.16)).frame(width: width, height: 7)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(width: 138, alignment: .leading)
                .background(.white.opacity(0.04))
                Spacer(minLength: 0)
            }
            .background(Color(white: 0.18))
            .clipShape(.rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.12)) }
            .place(in: CGRect(x: 0, y: 0, width: 440, height: 216))

            Text("Screen & System Audio Recording")
                .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .fixedSize()
                .position(x: 268, y: 23)
            VStack(spacing: 0) {
                row(width: 72, isOn: true)
                Divider()
                row(width: 96, isOn: false)
                Divider()
                HStack(spacing: Space.s) {
                    Text(verbatim: appName).font(.body.weight(.medium)).padding(.leading, 40)
                    Spacer()
                    MiniSwitch(isOn: isDone)
                }
                .padding(.horizontal, Space.s)
                .frame(height: 45)
                .opacity(isDone ? 1 : 0)
            }
            .background(.white.opacity(0.06), in: .rect(cornerRadius: 10))
            .place(in: Self.list)

            Image(systemName: "plus").font(.body.weight(.medium))
                .frame(width: 22, height: 22)
                .overlay { if route == .choose { Rectangle().strokeBorder(Color.accentColor).opacity(phase == .reach ? 1 : 0) } }
                .position(Self.plus)
            Image(systemName: "minus").font(.body.weight(.medium)).foregroundStyle(.tertiary)
                .position(x: Self.plus.x + 24, y: Self.plus.y)

            if route == .drop {
                HStack(spacing: Space.m) {
                    Color.clear.frame(width: 40, height: 40)
                    Text(verbatim: appName).font(.title3.weight(.medium)).fixedSize()
                    Spacer(minLength: 0)
                    Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                }
                .padding(.horizontal, Space.m)
                .background(.white.opacity(0.1), in: .rect(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)) }
                .place(in: CGRect(x: Self.tile.x - 32, y: Self.tile.y - 28, width: 232, height: 56))
                .opacity(isAllowed ? 0 : 1)
            }

            // The app on its way from the hand of the user to its place in the list.
            Image(nsImage: NSApp.applicationIconImage).resizable()
                .frame(width: 44, height: 44)
                .scaleEffect(isDone ? 0.68 : 1)
                .opacity(route == .drop || isDone ? 1 : 0)
                .position(route == .choose || phase != .rest ? Self.slot : Self.tile)
            Pointer().position(pointer(phase)).opacity(isAllowed ? 0 : 1)
        }
    }

    private func pointer(_ phase: Phase) -> CGPoint {
        switch (route, phase) {
        case (.drop, .rest): CGPoint(x: Self.tile.x + 6, y: Self.tile.y + 8)
        case (.drop, .reach): CGPoint(x: Self.slot.x + 6, y: Self.slot.y + 8)
        case (.drop, .done): CGPoint(x: Self.slot.x + 40, y: Self.slot.y + 40)
        case (.choose, .rest): CGPoint(x: 300, y: 250)
        case (.choose, _): CGPoint(x: Self.plus.x + 2, y: Self.plus.y + 3)
        }
    }

    private func row(width: CGFloat, isOn: Bool) -> some View {
        HStack(spacing: Space.m) {
            RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.18)).frame(width: 28, height: 28)
            Capsule().fill(.white.opacity(0.22)).frame(width: width, height: 8)
            Spacer()
            MiniSwitch(isOn: isOn, color: .white.opacity(0.35))
        }
        .padding(.horizontal, Space.s)
        .frame(height: 45)
    }
}

/// The keys of the chosen set, which go down one after the other when it changes.
struct KeysScene: View {
    let choice: ShortcutSet

    var body: some View {
        HStack(spacing: Space.m) {
            if let shortcut = choice.shortcuts[.openStage] {
                ForEach(Array(shortcut.symbols.enumerated()), id: \.offset) { index, key in
                    KeyCap(trigger: choice, delay: Double(index) * 0.07) {
                        Text(verbatim: String(key)).font(.system(size: 32, weight: .medium)).contentTransition(.opacity)
                    }
                }
            } else {
                KeyCap(trigger: choice, delay: 0) { Image("MenuBarIcon").resizable().frame(width: 36, height: 36) }
            }
        }
        .animation(.snappy(duration: 0.3), value: choice)
        .accessibilityHidden(true)
    }
}

private struct KeyCap<Label: View>: View {
    let trigger: ShortcutSet
    let delay: Double
    @ViewBuilder let label: Label

    var body: some View {
        label
            .frame(width: 84, height: 84)
            .background {
                RoundedRectangle(cornerRadius: 20).fill(LinearGradient(
                    colors: [Color(white: 0.34), Color(white: 0.24)], startPoint: .top, endPoint: .bottom
                ))
                RoundedRectangle(cornerRadius: 20).strokeBorder(LinearGradient(
                    colors: [.white.opacity(0.35), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom
                ))
            }
            .phaseAnimator([false, true, false], trigger: trigger) { key, isDown in
                key
                    .offset(y: isDown ? 5 : 0)
                    .background { RoundedRectangle(cornerRadius: 20).fill(Color(white: 0.05)).offset(y: 6) }
            } animation: { isDown in .snappy(duration: 0.14).delay(isDown ? delay : 0) }
            .shadow(color: .black.opacity(0.35), radius: 14, y: 12)
    }
}

/// The cards that people capture and measure first. Flat colours and hard edges make the first measurement exact.
struct PracticeScene: View {
    var body: some View {
        HStack(spacing: 40) {
            card(Color(red: 0.20, green: 0.47, blue: 0.97), "photo.fill", width: 190)
            card(Color(white: 0.92), "textformat", width: 140).foregroundStyle(Color(white: 0.45))
        }
        .accessibilityElement()
        .accessibilityLabel("A blue card and a light one, side by side")
    }

    private func card(_ color: Color, _ symbol: String, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 18)
            .fill(color)
            .frame(width: width, height: 124)
            .overlay { Image(systemName: symbol).font(.system(size: 34, weight: .medium)) }
    }
}

/// The menu of the app, with the shortcuts that were chosen.
struct MenuScene: View {
    let shortcuts: [GlobalAction: Shortcut]
    private static let items: [(LocalizedStringKey, String, GlobalAction)] = [
        ("Capture", "viewfinder", .openStage), ("Record", "record.circle", .record),
        ("Measure", "ruler", .measure), ("History", "clock", .history),
    ]

    var body: some View {
        VStack(alignment: .trailing, spacing: Space.s) {
            HStack(spacing: Space.l) {
                Spacer()
                Image("MenuBarIcon")
                    .padding(6)
                    .overlay { Rectangle().strokeBorder(Color.accentColor) }
                Image(systemName: "wifi")
                Image(systemName: "switch.2")
                Text(verbatim: "9:41")
            }
            .font(.title3.weight(.medium))
            .padding(.horizontal, Space.l)
            .frame(height: 44)
            .background(.primary.opacity(0.08), in: .capsule)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Self.items, id: \.2) { title, symbol, action in
                    HStack(spacing: Space.s) {
                        Image(systemName: symbol).frame(width: 20)
                        Text(title)
                        Spacer()
                        Text(verbatim: shortcuts[action]?.symbols ?? "").foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(height: 28)
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(width: 216)
            .background(.primary.opacity(0.1), in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.1)) }
            .padding(.trailing, 56)
        }
        .frame(width: 460)
        .risesIn()
        .accessibilityHidden(true)
    }
}

// MARK: - Pieces

private struct Readout: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .font(.readout)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.s)
            .frame(height: 26)
            .background(Color.accentColor, in: .rect(cornerRadius: 6))
            .fixedSize()
    }
}

private struct Pointer: View {
    var body: some View {
        Image(nsImage: NSCursor.arrow.image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(height: 30)
            // The tip is where the pointer points, and not the middle of the picture.
            .offset(x: 7, y: 11)
    }
}

/// A line with a short one across each end.
private nonisolated struct Gap: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            for x in [rect.minX + 0.5, rect.maxX - 0.5] {
                path.move(to: CGPoint(x: x, y: rect.minY))
                path.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
        }
    }
}

private struct MiniSwitch: View {
    let isOn: Bool
    var color = Color.accentColor

    var body: some View {
        Capsule()
            .fill(isOn ? color : .white.opacity(0.14))
            .frame(width: 34, height: 18)
            .overlay(alignment: isOn ? .trailing : .leading) { Capsule().fill(.white).frame(width: 20).padding(2) }
    }
}

private struct RecordingPill: View {
    var body: some View {
        HStack(spacing: Space.s) {
            Circle().fill(.red).frame(width: 9, height: 9)
            Text(verbatim: "0:07").font(.readout)
            RoundedRectangle(cornerRadius: 3).fill(Color.ink).frame(width: 10, height: 10)
                .frame(width: 26, height: 26)
                .background(Color.accentColor, in: .circle)
        }
        .padding(.leading, Space.m)
        .padding(.trailing, 5)
        .frame(height: 36)
        .background(Color(white: 0.26), in: .capsule)
        .overlay { Capsule().strokeBorder(.white.opacity(0.14)) }
        .fixedSize()
    }
}

private struct MiniWindow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0 ..< 3, id: \.self) { _ in Circle().fill(.white.opacity(0.22)).frame(width: 8, height: 8) }
                Spacer()
                Capsule().fill(.white.opacity(0.12)).frame(width: 120, height: 10)
                Spacer()
            }
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10).fill(LinearGradient(
                    colors: [Color(red: 0.36, green: 0.55, blue: 0.95), Color(red: 0.58, green: 0.42, blue: 0.92)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                VStack(alignment: .leading, spacing: 9) {
                    bar(76, 0.5)
                    bar(96, 0.22)
                    bar(88, 0.22)
                    bar(60, 0.22)
                    Spacer()
                    Capsule().fill(.white.opacity(0.3)).frame(width: 52, height: 18)
                }
                .frame(width: 100, alignment: .leading)
            }
        }
        .padding(14)
        .background(Color(white: 0.21))
    }

    private func bar(_ width: CGFloat, _ opacity: Double) -> some View {
        Capsule().fill(.white.opacity(opacity)).frame(width: width, height: 8)
    }
}

private struct MiniPhone: View {
    var body: some View {
        VStack(spacing: 10) {
            Capsule().fill(.black).frame(width: 30, height: 9)
            RoundedRectangle(cornerRadius: 10).fill(Color(red: 0.98, green: 0.52, blue: 0.36)).frame(height: 62)
            ForEach(0 ..< 4, id: \.self) { _ in RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.14)) }
        }
        .padding(10)
        .background(Color(white: 0.21), in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.16), lineWidth: 2) }
    }
}

private extension View {
    func place(in rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
}
