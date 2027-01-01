import AppKit
import SwiftUI

/// Shared look for the macOS 27 "widget" style: glass cards floating over
/// the desktop like Notification Center widgets. One place for radii,
/// spacing and type so every pane matches.
enum DS {
    /// Bottom corners of the open notch.
    static let openCornerRadius: CGFloat = 35
    static let cardRadius: CGFloat = 20
    static let cardSpacing: CGFloat = 10
    static let cardPadding: CGFloat = 14
    static let rowRadius: CGFloat = 12
    /// Bottom radius of the black "lid" under the hardware notch.
    static let lidRadius: CGFloat = 20
    /// Horizontal inset of lid + cards inside the notch shape (matches the
    /// shape's top flare so everything lines up with its straight edges).
    static let edgeInset: CGFloat = 12

    static let widgetStyleTag = "widget"

    static func cardTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
    }

    static func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.55))
    }
}

/// Text, symbols and quiet fills on the open notch's cards: white on dark
/// glass, black on light glass. The top of the notch is always black, so its
/// contents simply stay white.
extension Color {
    static let ink = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white : .black
    })
}

extension ShapeStyle where Self == Color {
    static var ink: Color { Color.ink }
}

extension SettingsStore {
    var isWidgetStyle: Bool { backgroundStyle == DS.widgetStyleTag }
}

// MARK: - Glass card

/// Behind-window blur for systems without Liquid Glass (macOS 14–25).
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

private struct GlassCardModifier: ViewModifier {
    var radius: CGFloat
    var tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            // System Liquid Glass: follows the Appearance transparency slider
            // and "Reduce transparency" automatically.
            content
                .glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: shape)
        } else {
            content
                .background(
                    ZStack {
                        VisualEffectBackground()
                        if let tint { tint }
                    }
                    .clipShape(shape)
                )
                .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
        }
    }
}

extension View {
    /// Glass widget card (no padding — add your own inside).
    /// Content cards get a faint dark tint by default so text stays legible
    /// over bright or busy windows (the system still adapts the glass).
    func glassCard(radius: CGFloat = DS.cardRadius, tint: Color? = Color.black.opacity(0.18)) -> some View {
        modifier(GlassCardModifier(radius: radius, tint: tint))
    }

    /// Widget card when the widget style is on, otherwise the classic flat
    /// translucent tile used on the black background.
    @ViewBuilder
    func adaptiveCard(_ widget: Bool, radius: CGFloat = DS.cardRadius, tint: Color? = nil,
                      classicRadius: CGFloat = 12) -> some View {
        if widget {
            glassCard(radius: radius, tint: tint)
        } else {
            background(RoundedRectangle(cornerRadius: classicRadius).fill(Color.white.opacity(0.05)))
        }
    }
}

// MARK: - Battery glyph (Notification Center battery widget look)

struct WidgetBatteryGlyph: View {
    let percent: Int
    var charging = false

    var body: some View {
        let level = CGFloat(min(max(percent, 0), 100)) / 100
        let color: Color = charging ? .green : (percent <= 20 ? .red : .green)
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(color)
                    .frame(width: max(2, 18 * level), height: 7)
                    .padding(.leading, 2)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: 24, height: 11)
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.white.opacity(0.45))
                .frame(width: 1.5, height: 4)
        }
    }
}

// MARK: - Concentric card radius

private struct NotchCardRadiusKey: EnvironmentKey {
    static let defaultValue: CGFloat = 14
}

extension EnvironmentValues {
    /// Corner radius for cards inside the open notch: the notch's bottom
    /// radius minus the outer inset, so card and notch corners share a centre.
    var notchCardRadius: CGFloat {
        get { self[NotchCardRadiusKey.self] }
        set { self[NotchCardRadiusKey.self] = newValue }
    }
}

// MARK: - Control Center module surface

extension View {
    /// macOS 27 Control Center module: lighter glass plus a thin specular
    /// rim that's brightest along the top edge.
    func ccModule(radius: CGFloat) -> some View {
        glassCard(radius: radius, tint: nil) // clear glass like CC modules
            .modifier(GlassRim(radius: radius))
    }
}

/// Where light catches the edge of the glass; stronger on light glass, where
/// a faint one can't be seen.
private struct GlassRim: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let light = scheme == .light
        content.overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(
                LinearGradient(colors: [Color.white.opacity(light ? 0.75 : 0.24), Color.white.opacity(light ? 0.3 : 0.05)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 0.8)
            .allowsHitTesting(false)
        )
    }
}

// MARK: - Light behind-window blur

/// Behind-window blur with a *weaker* radius than the system materials.
/// NSVisualEffectView has no radius setting, so this retunes the Gaussian
/// blur of its backdrop layer. If that layer can't be found (future macOS),
/// it falls back to blending the normal blur at 40 % — never crashes.
struct LightBlurBackground: NSViewRepresentable {
    var radius: CGFloat = 10

    func makeNSView(context: Context) -> LightBlurView {
        let view = LightBlurView()
        view.radius = radius
        return view
    }

    func updateNSView(_ view: LightBlurView, context: Context) {
        // Runs for every frame while the notch changes its size.
        guard view.radius != radius else { return }
        view.radius = radius
        view.needsLayout = true
    }

    final class LightBlurView: NSVisualEffectView {
        var radius: CGFloat = 10

        override init(frame: NSRect) {
            super.init(frame: frame)
            material = .hudWindow
            blendingMode = .behindWindow
            state = .active
            // Light or dark like the panel it is in.
            alphaValue = 0.4 // fallback until the blur is retuned
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func layout() {
            super.layout()
            retune()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.retune() }
        }

        /// The system builds the layers anew for the other mode.
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsLayout = true
            DispatchQueue.main.async { [weak self] in self?.retune() }
        }

        private func retune() {
            guard let root = layer else { return }
            var tuned = false
            func walk(_ layer: CALayer) {
                if String(describing: type(of: layer)).contains("Backdrop"),
                   let filters = layer.filters as? [NSObject], !filters.isEmpty {
                    for filter in filters where (filter.value(forKey: "name") as? String) == "gaussianBlur" {
                        tuned = true
                        // Setting it again makes the system build the blur anew.
                        guard (filter.value(forKey: "inputRadius") as? NSNumber)?.doubleValue != Double(radius) else { continue }
                        filter.setValue(radius, forKey: "inputRadius")
                        layer.filters = filters
                    }
                } else if layer !== root, layer.backgroundColor != nil, layer.opacity != 0.35 {
                    // The material's own dark tint/fill layers: soften them so
                    // the panel stays as see-through as the user tuned it.
                    layer.opacity = 0.35
                }
                layer.sublayers?.forEach(walk)
            }
            walk(root)
            let alpha: CGFloat = tuned ? 1 : 0.4
            if alphaValue != alpha { alphaValue = alpha }
        }
    }
}
