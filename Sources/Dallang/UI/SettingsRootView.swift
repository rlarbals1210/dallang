import AppKit
import SwiftUI

/// The settings tabs, in the order they are swiped through.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, notch, alerts, awake, ai

    var id: String { rawValue }

    var koName: String {
        switch self {
        case .general: return "일반"
        case .notch: return "노치"
        case .alerts: return "알림"
        case .awake: return "잠자기 방지"
        case .ai: return "AI"
        }
    }

    /// System Settings–style colored badge behind the icon.
    var badgeColor: Color {
        switch self {
        case .general: return Color(nsColor: .systemGray)
        case .notch: return Color(nsColor: .systemBlue)
        case .alerts: return Color(nsColor: .systemRed)
        case .awake: return Color(nsColor: .systemBrown)
        case .ai: return Color(nsColor: .systemPurple)
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape.fill"
        case .notch: return "rectangle.topthird.inset.filled"
        case .alerts: return "bell.badge.fill"
        case .awake: return "cup.and.saucer.fill"
        case .ai: return "sparkles"
        }
    }
}

/// The drawer: tab titles on top, the pane's form below (scrolls inside). Swipe
/// left / right on the trackpad to move between tabs.
struct SettingsDrawer: View {
    private static let lastPaneKey = "settings.lastPane"

    @Environment(\.notchCardRadius) private var cardRadius
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.notchHints) private var hints
    @State private var pane = SettingsDrawer.firstPane
    /// Which side the new pane slides in from.
    @State private var forward = true
    /// Titles and pane following the fingers; springs back to zero.
    @State private var pull = SwipePull.zero

    init() {}

    /// Where the user left off, or where an update is waiting.
    private static var firstPane: SettingsPane {
        guard AppUpdater.shared.newVersion == nil else { return .general }
        return SettingsPane(rawValue: UserDefaults.standard.string(forKey: lastPaneKey) ?? "") ?? .general
    }

    private var index: Int { SettingsPane.allCases.firstIndex(of: pane) ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            SettingsTabStrip(position: Double(index) + pull.turn, selected: pane, onSelect: select)
                .padding(.vertical, 8)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.horizontal, 12)

            // Same type scale as the rest of the notch: 12 pt rows,
            // 10.5 pt grey explanations, small controls.
            ZStack {
                SettingsPaneContent(pane: pane)
                    .scrollContentBackground(.hidden)
                    .scrollBounceBehavior(.always, axes: .vertical)
                    .font(.system(size: 12))
                    .controlSize(.small)
                    .toggleStyle(NotchSwitchStyle())
                    .buttonStyle(SettingsButtonStyle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(pane)
                    .transition(.asymmetric(
                        insertion: .offset(x: slideIn).combined(with: .opacity),
                        removal: .opacity))
            }
            .offset(pull.lean)
            .clipped() // the pane must not lean over the titles
        }
        .clipped()
        .horizontalSwipe(onPull: follow, onRelease: release)
        .ccModule(radius: cardRadius)
    }

    private var slideIn: CGFloat {
        (SettingsMotion.reduced ? 24 : 90) * (forward ? 1 : -1)
    }

    private func follow(_ target: SwipePull) {
        var target = target
        // Nothing beyond the first and last tab: only gives a little.
        let next = Double(index) + target.turn
        if next < 0 || next > Double(SettingsPane.allCases.count - 1) { target.turn *= 0.2 }
        if SettingsMotion.reduced { target.lean = .zero }
        guard target != pull else { return }
        // Sideways sticks to the fingers; scrolling is smoothed.
        withAnimation(target.lean.height == 0 ? nil : .interactiveSpring(response: 0.2, dampingFraction: 0.9)) { pull = target }
    }

    /// One tab per swipe; stops at both ends.
    private func release(_ step: Int) {
        let next = index + step
        guard step != 0, SettingsPane.allCases.indices.contains(next) else {
            withAnimation(SettingsMotion.bounce) { pull = .zero }
            return
        }
        if settings.hapticFeedback {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        select(SettingsPane.allCases[next])
    }

    private func select(_ item: SettingsPane) {
        guard item != pane, let next = SettingsPane.allCases.firstIndex(of: item) else { return }
        hints?.dismiss()
        forward = next > index
        withAnimation(SettingsMotion.bounce) {
            pane = item
            pull = .zero
        }
        UserDefaults.standard.set(item.rawValue, forKey: Self.lastPaneKey)
    }
}

struct SettingsPaneContent: View {
    let pane: SettingsPane

    var body: some View {
        switch pane {
        case .general: GeneralSettingsView()
        case .notch: NotchSettingsView()
        case .alerts: AlertSettingsView()
        case .awake: AwakeSettingsView()
        case .ai: AISettingsView()
        }
    }
}
