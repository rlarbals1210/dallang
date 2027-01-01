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

    var items: [SwitcherItem] = []
    var frames: [CGRect] = []
    /// Nil: not on this desktop, it fades in where it is.
    var origins: [CGRect?] = []
    var size = CGSize.zero
    @Published var selected = 0
    @Published var phase = Phase.gathered
}

/// Every open window spread over the screen, the picked one floating in front.
struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    let hover: (Int) -> Void
    let choose: (Int) -> Void
    let cancel: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                LightBlurBackground(radius: 26)
                Color.black.opacity(0.42)
            }
            .opacity(model.phase == .spread ? 1 : 0)
            .contentShape(Rectangle())
            .onTapGesture(perform: cancel)
            .zIndex(-1)
            ForEach(model.items.indices, id: \.self) { index in tile(index) }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private func tile(_ index: Int) -> some View {
        let item = model.items[index], frame = model.frames[index]
        let picked = index == model.selected, spread = model.phase == .spread
        let origin = SettingsMotion.reduced ? nil : model.origins[index]
        let place = spread ? frame : (origin ?? frame)
        let scale = scale(picked: picked, spread: spread, from: origin, to: frame)
        let visible = spread || (model.phase == .gathered ? origin != nil : picked)
        return SwitcherPicture(item: item, picked: picked && spread)
            .frame(width: frame.width, height: frame.height)
            .colorMultiply(Color(white: spread && !picked ? 0.72 : 1))
            .overlay(alignment: .bottom) {
                SwitcherLabel(item: item, picked: picked)
                    .frame(width: max(frame.width, 120), height: SwitcherLayout.label)
                    .offset(y: SwitcherLayout.label)
                    .opacity(spread ? 1 : 0)
            }
            .rotation3DEffect(.degrees(spread && !picked ? tilt(frame) : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .scaleEffect(scale)
            .opacity(visible ? 1 : 0)
            .contentShape(Rectangle())
            .onHover { if $0 { hover(index) } }
            .onTapGesture { choose(index) }
            .position(x: place.midX, y: place.midY)
            // The backdrop is at -1: nothing here may go below it.
            .zIndex(picked ? 1000 : Double(model.items.count - index))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(item))
            .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }

    private func spoken(_ item: SwitcherItem) -> String {
        [item.app.localizedName, item.title, item.window?.note].compactMap { $0 }.joined(separator: ", ")
    }

    /// Laid out once at its final size and only scaled from there: smoother.
    private func scale(picked: Bool, spread: Bool, from origin: CGRect?, to frame: CGRect) -> CGFloat {
        if spread { return picked ? 1.07 : 0.97 }
        guard let origin else { return 0.94 }
        return origin.width / max(frame.width, 1)
    }

    /// Turned towards the middle, the more the further out.
    private func tilt(_ frame: CGRect) -> Double {
        if SettingsMotion.reduced { return 0 }
        let half = max(model.size.width / 2, 1)
        let off = Double((frame.midX - half) / half)
        return off * -16
    }
}

private struct SwitcherPicture: View {
    let item: SwitcherItem
    let picked: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        ZStack {
            WindowPictureView(picture: WindowPictures.shared[item.id], radius: 11) {
                shape.fill(Color(white: 0.2).opacity(item.window == nil ? 0 : 0.85))
                if let icon = item.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: item.window == nil ? 104 : 72, maxHeight: item.window == nil ? 104 : 72)
                }
            }
            if let note = item.window?.note {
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
                .opacity(picked ? 1 : 0)
        }
        .shadow(color: .black.opacity(picked ? 0.55 : 0.3), radius: picked ? 26 : 10, y: picked ? 14 : 5)
    }
}

private struct SwitcherLabel: View {
    let item: SwitcherItem
    let picked: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let icon = item.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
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
