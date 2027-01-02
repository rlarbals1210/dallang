import SwiftUI

struct SwitcherItem: Identifiable {
    let id: Int
    let app: NSRunningApplication
    /// Nil for an app without windows.
    let window: AppWindow?
    let title: String
    let icon: NSImage?
}

@MainActor
final class SwitcherModel: ObservableObject {
    /// `gathered`: where the windows really are. `chosen`: the picked one flies
    /// back to its place, the others are gone.
    enum Phase { case gathered, spread, chosen }

    private(set) var plan: SwitcherPlan
    private(set) var items: [SwitcherItem] = []
    /// Nil: not on this desktop, it fades in where it is.
    private(set) var origins: [CGRect?] = []
    @Published var selected = 0
    @Published var phase = Phase.gathered
    /// Apps that were asked to quit and are still there.
    @Published var leaving: Set<pid_t> = []

    init(_ style: SwitcherStyle = .spread, screen: CGSize = .zero) {
        plan = SwitcherPlan(style, windows: [], screen: screen)
    }

    /// By app, those of one app have to be side by side.
    func arrange(_ items: [SwitcherItem], origins: [CGRect?]) {
        objectWillChange.send()
        self.items = items
        self.origins = origins
        plan = SwitcherPlan(plan.style, windows: items.map { $0.window?.size ?? CGSize(width: 420, height: 420) },
                            owners: items.map { Int($0.app.processIdentifier) }, screen: plan.screen)
    }

    /// An app is gone: the others move up, the window after its own is picked.
    func remove(_ pid: pid_t) {
        leaving.remove(pid)
        let kept = items.indices.filter { items[$0].app.processIdentifier != pid }
        selected = kept.firstIndex { $0 >= selected } ?? max(kept.count - 1, 0)
        arrange(kept.map { items[$0] }, origins: kept.map { origins[$0] })
    }
}

/// Every open window, standing the way the chosen style says.
struct SwitcherView: View {
    private struct Icon: Identifiable {
        let id: pid_t
        let place: Int
    }

    @ObservedObject var model: SwitcherModel
    let hover: (Int) -> Void
    /// The pointer came to an app's icon, or left it.
    let rest: (Int, Bool) -> Void
    let choose: (Int) -> Void
    let cancel: () -> Void

    private var isShown: Bool { model.phase == .spread }

    private var icons: [Icon] {
        model.plan.groups.enumerated().map { Icon(id: model.items[$1.lowerBound].app.processIdentifier, place: $0) }
    }

    var body: some View {
        // A panel comes and goes as a whole; otherwise the windows fly.
        let isAway = model.plan.style.hasPanel && !isShown
        ZStack(alignment: .topLeading) {
            backdrop.zIndex(-10_000)
            ForEach(icons) { icon($0) }
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in tile(index, item) }
        }
        .frame(width: model.plan.screen.width, height: model.plan.screen.height, alignment: .topLeading)
        .scaleEffect(isAway ? 0.97 : 1)
        .opacity(isAway ? 0 : 1)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var backdrop: some View {
        if model.plan.style.hasPanel {
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.16)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: cancel)
                SwitcherPanel(frame: model.plan.panel(model.selected), icons: model.plan.icons)
            }
        } else {
            ZStack {
                LightBlurBackground(radius: 26)
                Color.black.opacity(0.42)
            }
            .opacity(isShown ? 1 : 0)
            .contentShape(Rectangle())
            .onTapGesture(perform: cancel)
        }
    }

    private func icon(_ icon: Icon) -> some View {
        let group = model.plan.groups[icon.place], frame = model.plan.icons[icon.place], app = model.items[group.lowerBound]
        let picked = group.contains(model.selected)
        return SwitcherIcon(item: app, picked: picked, isLeaving: model.leaving.contains(icon.id))
            .frame(width: frame.width, height: frame.height)
            .contentShape(Rectangle())
            .onHover { rest(icon.place, $0) }
            .onTapGesture { choose(picked ? model.selected : group.lowerBound) }
            .position(x: frame.midX, y: frame.midY)
            .transition(.opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(app.app.localizedName ?? app.title)
            .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }

    private func tile(_ index: Int, _ item: SwitcherItem) -> some View {
        let style = model.plan.style, frame = model.plan.frames[index]
        let picked = index == model.selected, isLeaving = model.leaving.contains(item.app.processIdentifier)
        let pose = model.plan.pose(index, selected: model.selected, flat: SettingsMotion.reduced)
        let origin = SettingsMotion.reduced || style.hasPanel ? nil : model.origins[index]
        let place = isShown ? pose.center : origin.map { CGPoint(x: $0.midX, y: $0.midY) } ?? pose.center
        let light = (isShown ? pose.light : 1) * (isLeaving ? 0.5 : 1)
        return SwitcherPicture(item: item, picked: picked && isShown, isLeaving: isLeaving, style: style)
            .frame(width: frame.width, height: frame.height)
            .colorMultiply(Color(white: light))
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                SwitcherLabel(item: item, picked: picked, hasIcon: style != .apps)
                    .frame(width: max(frame.width, 120), height: SwitcherLayout.label)
                    .contentShape(Rectangle())
                    .offset(y: SwitcherLayout.label)
                    .opacity(isShown && pose.isNamed ? 1 : 0)
            }
            .background { if style.hasPanel { SwitcherMark(picked: picked) } }
            .rotation3DEffect(.degrees(isShown ? pose.tilt : 0), axis: (x: 0, y: 1, z: 0), perspective: style.perspective)
            .scaleEffect(scale(pose, from: origin, to: frame))
            .opacity(opacity(pose, picked: picked, isHere: origin != nil))
            .onHover { if $0 { hover(index) } }
            .onTapGesture { choose(index) }
            .position(place)
            .zIndex(pose.near)
            .transition(.opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(item))
            .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }

    private func spoken(_ item: SwitcherItem) -> String {
        [item.app.localizedName, item.title, item.window?.note].compactMap { $0 }.joined(separator: ", ")
    }

    /// Laid out once at its full size and only scaled from there: smoother.
    private func scale(_ pose: SwitcherPose, from origin: CGRect?, to frame: CGRect) -> CGFloat {
        if isShown || model.plan.style.hasPanel { return pose.scale }
        guard let origin else { return 0.94 }
        return origin.width / max(frame.width, 1)
    }

    private func opacity(_ pose: SwitcherPose, picked: Bool, isHere: Bool) -> Double {
        if isShown || model.plan.style.hasPanel { return pose.opacity }
        return (model.phase == .gathered ? isHere : picked) ? 1 : 0
    }
}

/// What the small pictures lie on, and the line under the apps' icons.
private struct SwitcherPanel: View {
    let frame: CGRect
    let icons: [CGRect]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        ZStack(alignment: .top) {
            LightBlurBackground(radius: 30)
            Color.black.opacity(0.45)
            if let icon = icons.first {
                Rectangle().fill(Color.white.opacity(0.12))
                    .frame(height: 1)
                    .padding(.horizontal, 28)
                    .offset(y: icon.maxY + 36 - frame.minY)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
        .contentShape(shape)
        .onTapGesture {} // between two pictures: not a click outside
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
    }
}

/// An app, with its name while it is picked.
private struct SwitcherIcon: View {
    let item: SwitcherItem
    let picked: Bool
    let isLeaving: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        ZStack {
            if let image = item.icon { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(isLeaving ? 0.4 : 1)
        .background(shape.fill(Color.white.opacity(0.17)).padding(-6).opacity(picked ? 1 : 0))
        .overlay(alignment: .bottom) {
            Text(isLeaving ? "종료하는 중" : item.app.localizedName ?? item.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .offset(y: 26)
                .opacity(picked ? 1 : 0)
        }
    }
}

/// Around a small picture and its name.
private struct SwitcherMark: View {
    let picked: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        shape.fill(Color.white.opacity(0.15))
            .overlay(shape.strokeBorder(Color(nsColor: .controlAccentColor), lineWidth: 2))
            .padding(EdgeInsets(top: -9, leading: -9, bottom: -SwitcherLayout.label - 6, trailing: -9))
            .opacity(picked ? 1 : 0)
    }
}

private struct SwitcherPicture: View {
    let item: SwitcherItem
    let picked: Bool
    let isLeaving: Bool
    let style: SwitcherStyle

    /// Behind an icon: nothing for an app without windows, unless another
    /// window would show through it.
    private var fill: Double {
        if style.overlaps { return 1 }
        return item.window == nil && style == .spread ? 0 : 0.85
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let isRaised = picked && !style.hasPanel
        let icon: CGFloat = style.hasPanel ? 64 : item.window == nil ? 104 : 72
        ZStack {
            WindowPictureView(picture: WindowPictures.shared[item.id], radius: 11) {
                shape.fill(Color(white: 0.2).opacity(fill))
                if style == .apps, item.window == nil {
                    Text("열린 창 없음").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                } else if let image = item.icon {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: icon, maxHeight: icon)
                }
            }
            if let note = isLeaving ? "종료하는 중" : item.window?.note {
                Text(note)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.65)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 8)
            }
        }
        .overlay {
            shape.strokeBorder(Color(nsColor: .controlAccentColor), lineWidth: 3)
                .padding(-5)
                .opacity(isRaised ? 1 : 0)
        }
        .shadow(color: .black.opacity(isRaised ? 0.55 : 0.3), radius: isRaised ? 26 : 10, y: isRaised ? 14 : 5)
    }
}

private struct SwitcherLabel: View {
    let item: SwitcherItem
    let picked: Bool
    let hasIcon: Bool

    var body: some View {
        HStack(spacing: 6) {
            if hasIcon, let icon = item.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
            Text(item.title)
                // One weight: while it changes, Korean letters disappear.
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(picked ? 1 : 0.75))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
        .padding(.top, 8)
    }
}
