import SwiftUI

/// Settings → ⌘Tab 창 전환, while it is on.
struct SwitcherSettingsView: View {
    @StateObject private var setup = PermissionSetup(fresh: false)
    @AppStorage(SwitcherStyle.key) private var style = SwitcherStyle.spread

    /// Seconds from one window to the next.
    private let pace = 1.5
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible())]

    var body: some View {
        Form {
            Section {
                TimelineView(.periodic(from: .now, by: pace)) { context in
                    let step = SettingsMotion.reduced ? 0 : Int(context.date.timeIntervalSinceReferenceDate / pace)
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(SwitcherStyle.allCases) { item in
                            SwitcherStyleCard(style: item, isChosen: item == style, step: step) { style = item }
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("모양")
            } footer: {
                SettingsNote(style.hint + (style.overlaps ? " 마우스로는 창을 눌러서 골라요." : "") + " 고른 모양은 다음 ⌘Tab부터 나와요.\n창을 고르는 중에 Q를 누르면 그 앱이 종료돼요.")
            }
            WindowPermissions(setup: setup)
        }
        .task { await setup.follow() }
        .onDisappear { setup.cancel() }
    }
}

/// One look, going through its windows.
private struct SwitcherStyleCard: View {
    let style: SwitcherStyle
    let isChosen: Bool
    let step: Int
    let choose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let stops = SwitcherStage.stops(style), selected = stops[(step + 1) % stops.count]
        Button(action: choose) {
            VStack(spacing: 7) {
                GeometryReader { geo in
                    ZStack {
                        Wallpaper()
                        Color.black.opacity(style.hasPanel ? 0.1 : 0.42)
                        SwitcherStage(style: style, size: geo.size, count: SwitcherStage.count(style), before: selected, selected: selected)
                            .animation(SettingsMotion.reduced ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: step)
                    }
                }
                .aspectRatio(FeatureDemoScene.size.width / FeatureDemoScene.size.height, contentMode: .fit)
                .clipShape(shape)
                .overlay(shape.strokeBorder(isChosen ? Color(nsColor: .controlAccentColor) : Color.white.opacity(0.14), lineWidth: isChosen ? 2.5 : 1))
                HStack(spacing: 5) {
                    if isChosen {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: .controlAccentColor))
                    }
                    Text(style.koName)
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(isChosen ? 1 : 0.7))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.koName)
        .accessibilityHint(style.hint)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
