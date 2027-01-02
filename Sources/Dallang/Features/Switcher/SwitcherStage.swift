import SwiftUI

/// A small screen with a few windows, standing the way the real ones would:
/// the same layout, only drawn smaller. For the settings.
struct SwitcherStage: View {
    /// The screen this stands for, in points across.
    private static let width: CGFloat = 1320

    private struct Window {
        let content: DemoWindow.Content
        /// Its app.
        let owner: Int
        /// On the desktop; the place in parts of the screen.
        let size: CGSize
        let x, y: CGFloat
    }

    private static let windows = [
        Window(content: .text, owner: 0, size: CGSize(width: 600, height: 390), x: 0.48, y: 0.58),
        Window(content: .chart, owner: 1, size: CGSize(width: 580, height: 370), x: 0.59, y: 0.50),
        Window(content: .video, owner: 2, size: CGSize(width: 640, height: 400), x: 0.40, y: 0.47),
        Window(content: .text, owner: 2, size: CGSize(width: 560, height: 380), x: 0.55, y: 0.42),
        Window(content: .chart, owner: 3, size: CGSize(width: 600, height: 380), x: 0.45, y: 0.64),
    ]

    let style: SwitcherStyle
    let size: CGSize
    let count: Int
    /// Picked before, picked now, and how far on the way from one to the other.
    let before: Int
    let selected: Int
    var part: CGFloat = 1
    /// 0: as on the desktop. 1: all there to pick from.
    var shown: CGFloat = 1
    /// The window in use. Nil while picking: the picked one is in front.
    var front: Int?
    var seconds = 1.3

    /// Enough to show what the style does: a board stays on one line.
    static func count(_ style: SwitcherStyle) -> Int { style == .board ? 4 : windows.count }

    /// The windows Tab goes through, one of each app if by app.
    static func stops(_ style: SwitcherStyle) -> [Int] {
        style == .apps ? SwitcherLayout.groups(windows.map(\.owner)).map(\.lowerBound) : Array(0..<count(style))
    }

    private static let colors: [NSColor] = [.systemOrange, .systemTeal, .systemPink, .systemGreen]

    private var zoom: CGFloat { size.width / Self.width }

    var body: some View {
        let screen = CGSize(width: Self.width, height: size.height / zoom)
        let used = Self.windows.prefix(count)
        let plan = SwitcherPlan(style, windows: used.map(\.size), owners: used.map(\.owner), screen: screen)
        ZStack(alignment: .topLeading) {
            if style.hasPanel {
                ForEach(0..<min(count, 3), id: \.self) { index in
                    onDesktop(index).zIndex(index == front ?? 0 ? -10 : Double(-20 - index))
                }
                panel(plan.panel(selected)).zIndex(-1)
                ForEach(plan.icons.indices, id: \.self) { place in
                    icon(plan.icons[place], Self.colors[place], picked: plan.groups[place].contains(selected)).zIndex(1)
                }
            }
            ForEach(0..<count, id: \.self) { index in tile(index, plan) }
        }
        .frame(width: size.width, height: size.height)
    }

    private func onDesktop(_ index: Int) -> some View {
        let window = Self.windows[index]
        return DemoWindow(content: window.content, seconds: seconds)
            .frame(width: window.size.width * zoom, height: window.size.height * zoom)
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            .position(x: size.width * window.x, y: size.height * window.y)
    }

    private func panel(_ panel: CGRect) -> some View {
        let shape = RoundedRectangle(cornerRadius: 30 * zoom, style: .continuous)
        return shape.fill(Color(white: 0.1).opacity(0.9))
            .overlay(shape.strokeBorder(Color.white.opacity(0.3), lineWidth: 0.7))
            .frame(width: panel.width * zoom, height: panel.height * zoom)
            .position(x: panel.midX * zoom, y: panel.midY * zoom)
            .opacity(Double(shown))
    }

    private func icon(_ frame: CGRect, _ color: NSColor, picked: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: frame.width * zoom * 0.26, style: .continuous)
        return shape.fill(Color(nsColor: color).gradient)
            .overlay(shape.strokeBorder(Color.white.opacity(picked ? 0.95 : 0), lineWidth: 1.5).padding(-2.5))
            .frame(width: frame.width * zoom, height: frame.height * zoom)
            .opacity(Double(shown))
            .position(x: frame.midX * zoom, y: frame.midY * zoom)
    }

    private func tile(_ index: Int, _ plan: SwitcherPlan) -> some View {
        let window = Self.windows[index], frame = plan.frames[index], picked = index == selected, isSmall = style.hasPanel
        let from = plan.pose(index, selected: before, flat: SettingsMotion.reduced)
        let to = plan.pose(index, selected: selected, flat: SettingsMotion.reduced)
        let pose = from.mixed(with: to, part)
        // The pictures on a panel don't come from the desktop, they only appear.
        let out = isSmall ? 1 : shown
        let x = size.width * window.x + (pose.center.x * zoom - size.width * window.x) * out
        let y = size.height * window.y + (pose.center.y * zoom - size.height * window.y) * out
        let real = window.size.width / frame.width
        let shade = (1 - pose.light) * Double(out)
        let opacity = isSmall ? pose.opacity * Double(shown) : 1 - (1 - pose.opacity) * Double(out)
        let order = front.map { index == $0 ? 1000 : Double(count - index) }
        return DemoWindow(content: window.content, seconds: seconds)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.black.opacity(shade)))
            .overlay(mark(isSmall).opacity(picked ? Double(shown) : 0))
            .frame(width: frame.width * zoom, height: frame.height * zoom)
            .overlay(name(frame).opacity(pose.isNamed ? Double(shown) : 0))
            .shadow(color: .black.opacity(0.4), radius: picked ? 8 : 4, y: picked ? 4 : 2)
            .rotation3DEffect(.degrees(pose.tilt * Double(out)), axis: (x: 0, y: 1, z: 0), perspective: style.perspective)
            .scaleEffect(real + (pose.scale - real) * out)
            .opacity(opacity)
            .position(x: x, y: y)
            .zIndex(isSmall ? pose.near : order ?? pose.near)
    }

    private func mark(_ isSmall: Bool) -> some View {
        RoundedRectangle(cornerRadius: isSmall ? 5 : 7, style: .continuous)
            .strokeBorder(Color(nsColor: .controlAccentColor), lineWidth: isSmall ? 1.3 : 2)
            .padding(isSmall ? -2 : -3)
    }

    /// A line for its title.
    private func name(_ frame: CGRect) -> some View {
        Capsule().fill(Color.white.opacity(0.6))
            .frame(width: min(frame.width * 0.4, 220) * zoom, height: 1.8)
            .offset(y: (frame.height / 2 + SwitcherLayout.label * 0.6) * zoom)
    }
}

private extension SwitcherPose {
    /// On the way to another one. What covers what changes at once.
    func mixed(with other: SwitcherPose, _ part: CGFloat) -> SwitcherPose {
        var pose = other
        pose.center.x = center.x + (other.center.x - center.x) * part
        pose.center.y = center.y + (other.center.y - center.y) * part
        pose.scale = scale + (other.scale - scale) * part
        pose.tilt = tilt + (other.tilt - tilt) * Double(part)
        pose.light = light + (other.light - light) * Double(part)
        pose.opacity = opacity + (other.opacity - opacity) * Double(part)
        return pose
    }
}
