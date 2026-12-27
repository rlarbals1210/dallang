import SwiftUI

/// Default button style inside the notch: a slightly larger invisible hit
/// area than the drawn label, plus a hover lift (scale + soft highlight) and
/// a press squish. The hover scale shrinks for wide buttons so full-width
/// rows only "breathe" while small icons pop.
struct NotchButtonStyle: ButtonStyle {
    /// Extra clickable margin around the label, in points. Layout is unchanged.
    var hitSlop: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        NotchButtonBody(configuration: configuration, hitSlop: hitSlop)
    }
}

private struct NotchButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let hitSlop: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false
    @State private var width: CGFloat = 0

    private var hoverScale: CGFloat {
        guard width > 0 else { return 1.06 }
        return 1 + min(0.12, 6 / width)
    }

    var body: some View {
        let active = hovering && isEnabled
        configuration.label
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { width = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, newWidth in width = newWidth }
                }
            )
            // Apple-like: no grey box on hover — just a touch brighter and a
            // tiny lift; pressing squeezes.
            .brightness(active ? 0.06 : 0)
            .scaleEffect(configuration.isPressed ? 0.92 : (active ? 1 + (hoverScale - 1) * 0.5 : 1))
            .animation(.spring(response: 0.26, dampingFraction: 0.7), value: active)
            .animation(.spring(response: 0.16, dampingFraction: 0.8), value: configuration.isPressed)
            // Grow the hit/hover area without changing layout.
            .padding(hitSlop)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .padding(-hitSlop)
    }
}

extension ButtonStyle where Self == NotchButtonStyle {
    static var notch: NotchButtonStyle { NotchButtonStyle() }
}
