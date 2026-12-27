import AppKit
import SwiftUI

/// One springy feel for everything that moves in the settings drawer. With
/// "Reduce motion" on in macOS, things just settle without bouncing.
@MainActor
enum SettingsMotion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Tabs, panes and content let go by a swipe.
    static var bounce: Animation {
        reduced ? .easeOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.62)
    }

    /// The drawer itself; calmer, because the whole notch grows with it.
    static func drawer(opening: Bool) -> Animation {
        .spring(response: 0.4, dampingFraction: opening && !reduced ? 0.7 : 0.86)
    }

    /// Down quickly, back with a wobble.
    static func press(_ pressed: Bool) -> Animation {
        if reduced { return .easeOut(duration: 0.12) }
        return pressed ? .spring(response: 0.14, dampingFraction: 0.9)
                       : .spring(response: 0.38, dampingFraction: 0.42)
    }
}

extension View {
    @MainActor
    func springyPress(_ pressed: Bool, scale: CGFloat = 0.9) -> some View {
        scaleEffect(pressed && !SettingsMotion.reduced ? scale : 1)
            .animation(SettingsMotion.press(pressed), value: pressed)
    }
}

/// Ordinary buttons in the drawer: a small glass pill.
struct SettingsButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, prominent: prominent)
    }

    private struct Pill: View {
        let configuration: ButtonStyle.Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(configuration.role == .destructive ? Color(nsColor: .systemRed) : .white)
                .padding(.horizontal, 10)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
                .springyPress(configuration.isPressed)
                .onHover { hovering = $0 }
        }

        private var fill: Color {
            let lit = (hovering || configuration.isPressed) && isEnabled
            if prominent { return Color(nsColor: .controlAccentColor).opacity(lit ? 1 : 0.88) }
            return .white.opacity(lit ? 0.2 : 0.13)
        }
    }
}

/// The tabs: no background of their own (the selection slides between them).
struct SettingsTabStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TabLabel(configuration: configuration)
    }

    private struct TabLabel: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .brightness(hovering ? 0.06 : 0)
                .springyPress(configuration.isPressed, scale: 0.86)
                .onHover { hovering = $0 }
        }
    }
}
