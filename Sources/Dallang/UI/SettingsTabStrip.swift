import AppKit
import SwiftUI

/// Where the tab titles sit. The one at `position` is large and exactly in the
/// middle (1 = the second tab, 1.5 = halfway to the third); the rest run out to
/// both sides.
struct TabStripLayout {
    /// Title widths in the middle and beside it.
    let large: [CGFloat]
    let small: [CGFloat]
    let gap: CGFloat

    /// 1 in the middle, 0 from one tab away.
    func nearness(_ index: Int, at position: Double) -> CGFloat {
        max(0, 1 - abs(CGFloat(index) - CGFloat(position)))
    }

    /// Centre of every title, measured from the middle of the strip.
    func centers(at position: Double) -> [CGFloat] {
        var centers: [CGFloat] = []
        var edge: CGFloat = 0
        for index in large.indices {
            let width = small[index] + (large[index] - small[index]) * nearness(index, at: position)
            centers.append(edge + width / 2)
            edge += width + gap
        }
        // Past the first or last tab this keeps going, for the bounce there.
        let middle = between(centers, at: position, clamped: false)
        return centers.map { $0 - middle }
    }

    /// Width of the title in the middle, changing on the way to the next one.
    func middleWidth(at position: Double) -> CGFloat {
        between(large, at: position, clamped: true)
    }

    private func between(_ values: [CGFloat], at position: Double, clamped: Bool) -> CGFloat {
        guard values.count > 1 else { return values.first ?? 0 }
        let lower = min(max(Int(position.rounded(.down)), 0), values.count - 2)
        var part = CGFloat(position) - CGFloat(lower)
        if clamped { part = min(max(part, 0), 1) }
        return values[lower] + (values[lower + 1] - values[lower]) * part
    }
}

struct TabTitle {
    let name: String
    let symbol: String
    let color: Color
}

/// Tabs inside a settings page: titles on top, one tab below. Swipe left /
/// right on the trackpad to move between them.
struct SwipeTabs<Content: View>: View {
    let tabs: [TabTitle]
    @Binding var index: Int
    @ViewBuilder let content: (Int) -> Content

    @EnvironmentObject private var settings: SettingsStore
    /// Which side the new tab slides in from.
    @State private var forward = true
    /// Titles and content following the fingers; springs back to zero.
    @State private var pull = SwipePull.zero

    init(tabs: [TabTitle], index: Binding<Int>, @ViewBuilder content: @escaping (Int) -> Content) {
        self.tabs = tabs
        self._index = index
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsTabStrip(tabs: tabs, position: Double(index) + pull.turn, selected: index, onSelect: select)
                .padding(.vertical, 6)
            ZStack {
                content(index)
                    .scrollBounceBehavior(.always, axes: .vertical)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(index)
                    .transition(.asymmetric(
                        insertion: .offset(x: slideIn).combined(with: .opacity),
                        removal: .opacity))
            }
            .offset(pull.lean)
            .clipped() // the content must not lean over the titles
        }
        .horizontalSwipe(onPull: follow, onRelease: release)
    }

    private var slideIn: CGFloat {
        (SettingsMotion.reduced ? 24 : 90) * (forward ? 1 : -1)
    }

    private func follow(_ target: SwipePull) {
        var target = target
        // Nothing beyond the first and last tab: only gives a little.
        let next = Double(index) + target.turn
        if next < 0 || next > Double(tabs.count - 1) { target.turn *= 0.2 }
        if SettingsMotion.reduced { target.lean = .zero }
        guard target != pull else { return }
        // Sideways sticks to the fingers; scrolling is smoothed.
        withAnimation(target.lean.height == 0 ? nil : .interactiveSpring(response: 0.2, dampingFraction: 0.9)) { pull = target }
    }

    /// One tab per swipe; stops at both ends.
    private func release(_ step: Int) {
        let next = index + step
        guard step != 0, tabs.indices.contains(next) else {
            withAnimation(SettingsMotion.bounce) { pull = .zero }
            return
        }
        if settings.hapticFeedback {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        select(next)
    }

    private func select(_ next: Int) {
        guard next != index else { return }
        forward = next > index
        withAnimation(SettingsMotion.bounce) {
            index = next
            pull = .zero
        }
    }
}

/// The titles above the tabs. The glass pill stays in the middle and the
/// titles move through it, so what is inside it is always the current tab.
struct SettingsTabStrip: View {
    let tabs: [TabTitle]
    /// The current tab, plus how far the fingers have pulled towards another.
    let position: Double
    let selected: Int
    let onSelect: (Int) -> Void

    static let height: CGFloat = 28

    var body: some View {
        GeometryReader { area in
            Titles(tabs: tabs, position: position, width: area.size.width, selected: selected, onSelect: onSelect)
        }
        .frame(height: Self.height)
    }

    /// Redrawn for every step of the animation, so size, colour and place of
    /// all titles change together.
    private struct Titles: View, Animatable {
        let tabs: [TabTitle]
        /// Measured once per strip, not for every step of the animation.
        private let small: [CGFloat]
        private let large: [CGFloat]
        var position: Double
        let width: CGFloat
        let selected: Int
        let onSelect: (Int) -> Void

        init(tabs: [TabTitle], position: Double, width: CGFloat, selected: Int, onSelect: @escaping (Int) -> Void) {
            self.tabs = tabs
            self.position = position
            self.width = width
            self.selected = selected
            self.onSelect = onSelect
            small = tabs.map { Self.textWidth($0.name, Self.smallSize) }
            large = tabs.map { Self.textWidth($0.name, Self.largeSize) + Self.iconSpace }
        }

        private static let smallSize: CGFloat = 13
        private static let largeSize: CGFloat = 16
        private static let iconSize: CGFloat = 17
        private static let iconSpace: CGFloat = 23

        private static func textWidth(_ text: String, _ size: CGFloat) -> CGFloat {
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
        }

        var animatableData: Double {
            get { position }
            set { position = newValue }
        }

        var body: some View {
            let layout = TabStripLayout(large: large, small: small, gap: max(36, width * 0.075))
            let centers = layout.centers(at: position)
            ZStack {
                pill
                    .frame(width: layout.middleWidth(at: position) + 26, height: SettingsTabStrip.height)
                    .position(x: width / 2, y: SettingsTabStrip.height / 2)
                ForEach(tabs.indices, id: \.self) { index in
                    title(index, nearness: layout.nearness(index, at: position))
                        .position(x: width / 2 + centers[index], y: SettingsTabStrip.height / 2)
                }
            }
            // Titles fade out at both ends instead of being cut off.
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1),
                ], startPoint: .leading, endPoint: .trailing)
            }
        }

        private var pill: some View {
            Capsule()
                .fill(Color.white.opacity(0.17))
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.1)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.8)
                }
        }

        private func title(_ index: Int, nearness: CGFloat) -> some View {
            let tab = tabs[index]
            return Button { onSelect(index) } label: {
                HStack(spacing: 0) {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: Self.iconSize, height: Self.iconSize)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tab.color.gradient))
                        .scaleEffect(max(nearness, 0.01))
                        .opacity(nearness * nearness)
                        .frame(width: Self.iconSpace * nearness, alignment: .leading)
                    Text(tab.name)
                        .font(.system(size: Self.smallSize + (Self.largeSize - Self.smallSize) * nearness, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42 + 0.58 * nearness))
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 10)
                .frame(height: SettingsTabStrip.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsTabStyle())
            .accessibilityLabel(tab.name)
            .accessibilityAddTraits(index == selected ? .isSelected : [])
        }
    }
}
