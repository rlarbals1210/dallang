import CoreGraphics
import Foundation

/// How ⌘Tab looks, chosen in Settings → ⌘Tab 창 전환. Finding the windows,
/// their order, pictures and keys are the same for all.
enum SwitcherStyle: String, CaseIterable, Identifiable {
    /// All over the screen, small on a board, by app, turned cards, a pile.
    case spread, board, apps, cards, pile

    static let key = "switcher.style"

    static var chosen: SwitcherStyle { SwitcherStyle(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .spread }

    var id: String { rawValue }

    var koName: String {
        switch self {
        case .spread: return "창 펼치기"
        case .board: return "작은 그림"
        case .apps: return "앱별로 보기"
        case .cards: return "카드 넘기기"
        case .pile: return "창 더미"
        }
    }

    var hint: String {
        switch self {
        case .spread: return "열린 창이 화면 가득 펼쳐져요. 한눈에 보고 고르기 가장 편해요."
        case .board: return "가운데 판에 창을 작게 모아 보여줘요. 뒤 화면이 덜 가려져요."
        case .apps: return "Tab으로 앱을 고르고, 화살표로 그 앱의 창을 골라요. macOS 기본과 가장 비슷해요."
        case .cards: return "고른 창이 가운데 크게 서고, 양옆은 비스듬히 기울어요."
        case .pile: return "창이 뒤로 줄지어 서고, Tab을 누르면 다음 창이 앞으로 나와요."
        }
    }

    /// The windows cover each other, and move when another one is picked. The
    /// pointer then only picks by clicking, or they would run from under it.
    var overlaps: Bool { self == .cards || self == .pile }

    /// Small pictures on a panel that comes and goes as a whole. In the others
    /// the windows fly from where they are.
    var hasPanel: Bool { self == .board || self == .apps }

    /// How strongly the far side of a turned window shrinks.
    var perspective: CGFloat { self == .spread ? 0.6 : 0.4 }
}

/// How one window stands on the screen.
struct SwitcherPose: Equatable {
    var center: CGPoint
    var scale: CGFloat = 1
    /// Degrees, around its own upright middle.
    var tilt: Double = 0
    var light: Double = 1
    var opacity: Double = 1
    /// The higher one covers the lower one.
    var near: Double
    var isNamed = true
}

/// Where everything goes in one style, and where the keys lead.
struct SwitcherPlan {
    let style: SwitcherStyle
    /// The whole screen.
    let screen: CGSize
    /// Each window at its full size.
    let frames: [CGRect]
    /// By app: whose windows are whose, and their icons. Otherwise empty.
    let groups: [Range<Int>]
    let icons: [CGRect]

    /// `owners`: the app of each window, those of one app side by side.
    init(_ style: SwitcherStyle, windows: [CGSize], owners: [Int] = [], screen: CGSize) {
        self.style = style
        self.screen = screen
        let area = CGRect(origin: .zero, size: screen)
        let inner = area.insetBy(dx: area.width * 0.08, dy: area.height * 0.1)
        var groups: [Range<Int>] = [], icons: [CGRect] = []
        switch style {
        case .spread:
            frames = SwitcherLayout.spread(windows, in: area.insetBy(dx: area.width * 0.06, dy: area.height * 0.09))
        case .board:
            frames = SwitcherLayout.board(windows, in: inner)
        case .apps:
            groups = SwitcherLayout.groups(owners)
            icons = SwitcherLayout.icons(groups.count, in: inner)
            let top = (icons.first?.maxY ?? inner.minY) + SwitcherLayout.underIcons
            let under = CGRect(x: inner.minX, y: top, width: inner.width, height: inner.maxY - top)
            frames = groups.flatMap { SwitcherLayout.board(Array(windows[$0]), in: under, isHigh: true) }
        case .cards, .pile:
            let box = Self.box(screen)
            frames = windows.map { window in
                let size = SwitcherLayout.card(window, in: box)
                return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
            }
        }
        self.groups = groups
        self.icons = icons
    }

    /// The app whose windows are shown.
    func group(of index: Int) -> Range<Int> { groups.first { $0.contains(index) } ?? frames.indices }

    /// What the small pictures lie on. By app it stays equally wide, and the
    /// icons stay where they are.
    func panel(_ selected: Int) -> CGRect {
        let all = SwitcherLayout.around(frames + icons)
        let shown = style == .apps ? SwitcherLayout.around(Array(frames[group(of: selected)]) + icons) : all
        return CGRect(x: all.minX - 28, y: shown.minY - 28, width: all.width + 56, height: shown.height + SwitcherLayout.label + 52)
    }

    // MARK: Keys

    /// Around, past the ends. By app, Tab goes to the next app and the arrows
    /// to its other windows.
    func step(from index: Int, by step: Int, isTab: Bool) -> Int {
        guard !frames.isEmpty else { return 0 }
        func around(_ value: Int, _ count: Int) -> Int { ((value % count) + count) % count }
        guard style == .apps, !groups.isEmpty else { return around(index + step, frames.count) }
        if isTab {
            let app = groups.firstIndex { $0.contains(index) } ?? (step > 0 ? -1 : 0)
            return groups[around(app + step, groups.count)].lowerBound
        }
        let own = group(of: index)
        return own.lowerBound + around(index - own.lowerBound + step, own.count)
    }

    /// Up or down.
    func row(from index: Int, down: Bool) -> Int {
        switch style {
        case .spread, .board:
            return SwitcherLayout.neighbour(of: index, in: frames, down: down)
        case .apps:
            let own = group(of: index)
            guard own.contains(index) else { return index }
            let found = own.lowerBound + SwitcherLayout.neighbour(of: index - own.lowerBound, in: Array(frames[own]), down: down)
            return found == index ? step(from: index, by: down ? 1 : -1, isTab: false) : found
        case .cards:
            return step(from: index, by: down ? 1 : -1, isTab: false)
        case .pile:
            return step(from: index, by: down ? -1 : 1, isTab: false) // up is further back
        }
    }

    // MARK: Standing

    /// Where a window stands while `selected` is picked. `flat`: with "Reduce
    /// motion" on, nothing is turned.
    func pose(_ index: Int, selected: Int, flat: Bool = false) -> SwitcherPose {
        let frame = frames[index], picked = index == selected
        var pose = SwitcherPose(center: CGPoint(x: frame.midX, y: frame.midY), near: picked ? 1000 : Double(frames.count - index))
        switch style {
        case .spread:
            pose.scale = picked ? 1.07 : 0.97
            pose.light = picked ? 1 : 0.72
            // Turned towards the middle, the more the further out.
            let half = max(screen.width / 2, 1)
            pose.tilt = picked ? 0 : Double((frame.midX - half) / half) * -16
        case .board:
            break
        case .apps:
            pose.opacity = group(of: selected).contains(index) ? 1 : 0
        case .cards:
            card(&pose, steps: steps(from: selected, to: index), width: frame.width)
        case .pile:
            pile(&pose, behind: (index - selected + frames.count) % frames.count, height: frame.height)
        }
        if flat { pose.tilt = 0 }
        return pose
    }

    /// The picked card in the middle, the next ones to the right, the last to
    /// the left of it: a ring, so there are always some on both sides.
    private func steps(from selected: Int, to index: Int) -> Int {
        let ahead = (index - selected + frames.count) % frames.count
        return ahead * 2 > frames.count ? ahead - frames.count : ahead
    }

    private func card(_ pose: inout SwitcherPose, steps: Int, width: CGFloat) {
        guard steps != 0 else { return }
        let side: CGFloat = steps > 0 ? 1 : -1, far = abs(steps)
        pose.scale = far == 1 ? 0.84 : 0.8
        // Their outer edges at even steps, so a narrow one isn't lost behind a
        // wide one. Turned this far it is two thirds as wide.
        let edge = screen.width * (0.39 + 0.063 * CGFloat(min(far, 4) - 1))
        pose.center.x = screen.width / 2 + side * (edge - width * pose.scale / 3)
        pose.tilt = Double(side) * -48
        pose.light = 0.7
        pose.opacity = far > 3 ? 0 : 1
        pose.near = Double(-far)
        pose.isNamed = false
    }

    /// From the front at the lower left to the back at the upper right.
    private func pile(_ pose: inout SwitcherPose, behind: Int, height: CGFloat) {
        let box = Self.box(screen), last = 6
        let deep = CGFloat(min(behind, last)), scale = 1 / (1 + 0.112 * deep)
        // A few windows alone stand nearer to the middle.
        let few = CGFloat(min(frames.count - 1, 4)) / 4
        pose.center.x = screen.width / 2 + box.width * (-0.37 * few + (0.44 - 0.03 * deep) * deep * scale)
        // Level at the top: that is the part that shows.
        let top = screen.height / 2 + box.height * (0.2 * few - 0.3 * deep * scale * 0.72) - box.height * scale / 2
        pose.center.y = top + height * scale / 2
        pose.scale = scale
        pose.tilt = -24
        pose.light = max(1 - 0.13 * Double(behind), 0.3)
        pose.opacity = behind > last ? 0 : 1
        pose.near = Double(-behind)
        pose.isNamed = behind == 0
    }

    /// The largest a card gets.
    private static func box(_ screen: CGSize) -> CGSize { CGSize(width: screen.width * 0.43, height: screen.height * 0.5) }
}
