import SwiftUI

/// On/off switch for the settings drawer. macOS greys out its own switches in
/// a window without keyboard focus, and the notch rarely has it (it must not
/// take typing away from the app in use), so "on" looked like "off".
/// Drawn here, "on" always shows the system accent color.
struct NotchSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            NotchSwitch(isOn: configuration.$isOn)
        }
        // Read as the ordinary switch by VoiceOver.
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

private struct NotchSwitch: View {
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { isOn.toggle() } label: { EmptyView() }
            .buttonStyle(Track(isOn: isOn))
            .opacity(isEnabled ? 1 : 0.4)
    }

    /// The knob stretches while pressed and lands with a small bounce.
    private struct Track: ButtonStyle {
        let isOn: Bool

        func makeBody(configuration: Configuration) -> some View {
            Capsule()
                .fill(isOn ? Color(nsColor: .controlAccentColor) : Color.white.opacity(0.2))
                .frame(width: 40, height: 18)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(.white)
                        .frame(width: configuration.isPressed ? 28 : 24, height: 14)
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                        .padding(2)
                }
                .contentShape(Capsule())
                .animation(SettingsMotion.bounce, value: isOn)
                .springyPress(configuration.isPressed, scale: 0.94)
        }
    }
}
