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

/// The titles above the settings. The glass pill stays in the middle and the
/// titles move through it, so what is inside it is always the current tab.
struct SettingsTabStrip: View {
    /// The current tab, plus how far the fingers have pulled towards another.
    let position: Double
    let selected: SettingsPane
    let onSelect: (SettingsPane) -> Void

    static let height: CGFloat = 28

    var body: some View {
        GeometryReader { area in
            Titles(position: position, width: area.size.width, selected: selected, onSelect: onSelect)
        }
        .frame(height: Self.height)
    }

    /// Redrawn for every step of the animation, so size, colour and place of
    /// all titles change together.
    private struct Titles: View, Animatable {
        var position: Double
        let width: CGFloat
        let selected: SettingsPane
        let onSelect: (SettingsPane) -> Void

        private static let smallSize: CGFloat = 13
        private static let largeSize: CGFloat = 16
        private static let iconSize: CGFloat = 17
        private static let iconSpace: CGFloat = 23
        private static let small = SettingsPane.allCases.map { textWidth($0.koName, smallSize) }
        private static let large = SettingsPane.allCases.map { textWidth($0.koName, largeSize) + iconSpace }

        private static func textWidth(_ text: String, _ size: CGFloat) -> CGFloat {
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
        }

        var animatableData: Double {
            get { position }
            set { position = newValue }
        }

        var body: some View {
            // Four or five titles show at once, whatever the notch's width.
            let layout = TabStripLayout(large: Self.large, small: Self.small, gap: max(36, width * 0.075))
            let centers = layout.centers(at: position)
            ZStack {
                pill
                    .frame(width: layout.middleWidth(at: position) + 26, height: SettingsTabStrip.height)
                    .position(x: width / 2, y: SettingsTabStrip.height / 2)
                ForEach(Array(SettingsPane.allCases.enumerated()), id: \.element) { index, pane in
                    title(pane, nearness: layout.nearness(index, at: position))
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

        private func title(_ pane: SettingsPane, nearness: CGFloat) -> some View {
            Button { onSelect(pane) } label: {
                HStack(spacing: 0) {
                    Image(systemName: pane.systemImage)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: Self.iconSize, height: Self.iconSize)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(pane.badgeColor.gradient))
                        .scaleEffect(max(nearness, 0.01))
                        .opacity(nearness * nearness)
                        .frame(width: Self.iconSpace * nearness, alignment: .leading)
                    Text(pane.koName)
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
            .accessibilityLabel(pane.koName)
            .accessibilityAddTraits(pane == selected ? .isSelected : [])
        }
    }
}
