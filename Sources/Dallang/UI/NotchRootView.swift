import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Root SwiftUI view hosted in the notch panel. Draws the morphing notch shape
/// and switches between the closed sliver and the open hub.
struct NotchRootView: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject private var awakeFeedback = AwakeToggleFeedback.shared
    @ObservedObject private var awake = AwakeManager.shared
    @ObservedObject private var music = MusicManager.shared

    /// Top-corner flare radius of the closed shape. The closed content is
    /// padded by this much per side so the shape's *body* (bounds minus the
    /// flares) exactly covers the hardware cutout + wings.
    // 0 = straight sides when closed (the outward flare poked out past the bezel).
    private let closedFlareRadius: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            notch
                .overlay(alignment: .top) { quickPeek }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    private var notchShape: NotchShape {
        NotchShape(
            // No outward flare open or closed: it poked out past the bezel.
            topCornerRadius: 0,
            bottomCornerRadius: vm.state == .open ? DS.openCornerRadius : 13
        )
    }

    private var backgroundFill: AnyShapeStyle {
        // Closed = always pure black: the shape merges with the hardware notch,
        // and any gradient visibly "breaks" across the cutout.
        guard vm.state == .open else { return AnyShapeStyle(Color.black) }
        switch settings.backgroundStyle {
        case DS.widgetStyleTag:
            // Drawn by `translucentBackdrop` (blur + fade) instead.
            return AnyShapeStyle(Color.clear)
        case "artwork":
            return AnyShapeStyle(LinearGradient(
                colors: [music.artworkTint.opacity(0.45), .black],
                startPoint: .top, endPoint: .bottom))
        default:
            return AnyShapeStyle(Color.black)
        }
    }

    /// Open body: lightly blurred glass under a full-height black→clear
    /// gradient — black where it meets the hardware notch, see-through below.
    @ViewBuilder
    private var translucentBackdrop: some View {
        if vm.state == .open && settings.isWidgetStyle {
            // One even background for the whole open notch — the same
            // light glass as the "big card", no black band at the top.
            GeometryReader { geo in
                let h = max(geo.size.height, 1)
                let notchEnd = min(vm.geometry.notchSize.height / h, 0.4)
                ZStack {
                    LightBlurBackground(radius: 5)
                    // Black at the top (continuous with the hardware notch),
                    // easing out over the *whole* height so there's no
                    // visible edge — bottom stays as see-through as before.
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: notchEnd),
                        .init(color: .black.opacity(0.86), location: notchEnd + (1 - notchEnd) * 0.15),
                        .init(color: .black.opacity(0.62), location: notchEnd + (1 - notchEnd) * 0.35),
                        .init(color: .black.opacity(0.38), location: notchEnd + (1 - notchEnd) * 0.58),
                        .init(color: .black.opacity(0.20), location: notchEnd + (1 - notchEnd) * 0.80),
                        .init(color: .black.opacity(0.12), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    @State private var pinPulse = 0

    /// Press and hold: pin (opening a closed notch first) or unpin.
    private func togglePin() {
        if settings.hapticFeedback {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            if vm.state == .closed {
                vm.open()
                vm.isPinned = true
            } else {
                vm.isPinned.toggle()
            }
        }
        if vm.isPinned {
            vm.cancelPendingClose()
            pinPulse += 1
        }
    }

    /// Keep-awake on/off; the closed notch's cup confirms it.
    static func toggleKeepAwake(haptic: Bool) {
        let awake = AwakeManager.shared
        awake.toggle()
        let on = awake.isEffectivelyAwake
        if haptic {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
        // Icon only, at the cup's own spot in the closed notch.
        AwakeToggleFeedback.shared.toggled(on: on)
    }

    /// Keep-awake timer: scroll anywhere on the closed notch, or on the top
    /// band of the open one. Only listens while the cup was turned on by hand.
    @ViewBuilder
    private var awakeScrollArea: some View {
        if awake.isActive, awake.isEffectivelyAwake {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: vm.geometry.notchSize.height)
                .scrollWheelSteps { adjustAwake($0) }
                .allowsHitTesting(false)
        }
    }

    private func adjustAwake(_ direction: Int) {
        if vm.state == .closed { vm.cancelHoverOpen() }
        let before = awake.minutesLeft()
        awake.stepTime(direction)
        AwakeToggleFeedback.shared.adjusted()
        if settings.hapticFeedback, awake.minutesLeft() != before {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private var notch: some View {
        ZStack(alignment: .top) {
            if vm.state == .open {
                OpenNotchView()
                    // Top-anchored: when the height animates (settings
                    // drawer, auto height) the cards stay where they are.
                    .frame(width: vm.openSize.width, height: vm.openSize.height, alignment: .top)
                    // Content fades with the shape; OpenNotchView staggers its parts.
                    .transition(.asymmetric(
                        insertion: .opacity,
                        removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))))
            } else {
                ClosedNotchView()
                    .frame(height: vm.geometry.notchSize.height)
                    .padding(.horizontal, closedFlareRadius)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .background(
            notchShape
                .fill(backgroundFill)
                .shadow(color: .black.opacity(vm.state == .open && !settings.isWidgetStyle ? 0.6 : 0),
                        radius: 14, y: 6)
        )
        .background(translucentBackdrop)
        .clipShape(notchShape)
        .overlay {
            // Glow only when open — and always present in the hierarchy with
            // stable identity, faded via opacity. Conditionally INSERTING the
            // stroke would lay it out at the final open bounds instantly while
            // the shape is still morphing (it would have no prior geometry to
            // interpolate from).
            // Control Center glass rim: a thin light edge, brightest along
            // the lower curve where light "catches" the glass, fading out
            // toward the black top so it never outlines the hardware notch.
            notchShape
                .stroke(
                    LinearGradient(stops: [
                        .init(color: .white.opacity(0.0), location: 0),
                        .init(color: .white.opacity(0.0), location: 0.12),
                        .init(color: .white.opacity(0.16), location: 0.45),
                        .init(color: .white.opacity(0.32), location: 1),
                    ], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
                .overlay(
                    // Soft inner sheen just inside the edge.
                    notchShape
                        .stroke(Color.white.opacity(0.06), lineWidth: 3)
                        .blur(radius: 2)
                        .clipShape(notchShape)
                )
                .opacity(vm.state == .open ? 1 : 0)
                .allowsHitTesting(false)
        }
        .overlay(
            // Seal the seam against the physical notch (closed only — when
            // open the whole body is glass, so a black line would show).
            Rectangle().fill(.black).frame(height: 1)
                .opacity(vm.state == .closed ? 1 : 0),
            alignment: .top
        )
        .overlay(alignment: .top) { awakeScrollArea }
        .contentShape(notchShape)
        // Keep the clear cutout pinned over the hardware notch when the wings
        // are asymmetric (the container is centered on the screen).
        .offset(x: vm.state == .closed ? (vm.rightWingWidth - vm.leftWingWidth) / 2 : 0)
        // The notch itself (camera cutout area; when open, the whole empty
        // band beside it — hover usually opens it before a click lands):
        // double-click toggles keep-awake, press and hold toggles pin.
        // Laid out after the offset, so it sits on the cutout.
        .overlay(alignment: .top) {
            Color.clear
                .frame(width: vm.state == .open ? vm.openSize.width : vm.geometry.notchSize.width,
                       height: vm.geometry.notchSize.height)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { Self.toggleKeepAwake(haptic: settings.hapticFeedback) }
                .onLongPressGesture(minimumDuration: 0.45) { togglePin() }
        }
        // Pinned: a small pin left of the cutout (mirrors the cup on the right).
        .overlay(alignment: .top) {
            if vm.state == .open, vm.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .rotationEffect(.degrees(45))
                    .symbolEffect(.bounce, value: pinPulse)
                    .frame(width: 18, height: vm.geometry.notchSize.height)
                    .offset(x: -(vm.geometry.notchSize.width / 2 + 12))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .notchHelp("노치를 꾹 누르면 고정을 풀어요.")
                    .allowsHitTesting(false)
            }
        }
        // Open notch: the same cup as the closed notch, right of the camera
        // cutout — stays while keep-awake is on (like the pin on the left);
        // after turning off, an empty cup shows briefly.
        .overlay(alignment: .top) {
            if vm.state == .open, awake.isEffectivelyAwake || awakeFeedback.flash != nil {
                AwakeClosedIndicator(open: true)
                    .frame(height: vm.geometry.notchSize.height)
                    .offset(x: vm.geometry.notchSize.width / 2 + 12)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.notchHints, vm.hints)
        .overlay {
            if vm.state == .open {
                NotchHintOverlay(hints: vm.hints, screenRect: vm.openNotchScreenRect, top: vm.geometry.notchSize.height)
            }
        }
        .onChange(of: vm.openSize) { _, _ in vm.hints.dismiss() }
        .animation(SettingsMotion.reduced ? nil : .easeInOut(duration: 0.23), value: vm.openSize.width)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: vm.leftWingWidth)
        // Same spring as the settings drawer, so the shape and the drawer move as one.
        .animation(SettingsMotion.drawer(opening: vm.settingsExpanded), value: vm.openSize.height)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: vm.rightWingWidth)
        .onHover { hovering in
            switch vm.state {
            case .closed:
                vm.hoverChanged(hovering)
            case .open:
                vm.openNotchHoverChanged(hovering)
            }
        }
        .onTapGesture {
            if vm.state == .closed { vm.open() }
        }
        .contextMenu {
            Button(vm.state == .open ? "노치 닫기" : "노치 열기") { vm.toggle() }
            Button("설정…") {
                NotificationCenter.default.post(name: .dallangOpenSettings, object: nil)
            }
            Divider()
            Button("Dallang 종료") { NSApp.terminate(nil) }
        }
        .animation(vm.state == .open ? NotchViewModel.openAnimation : NotchViewModel.closeAnimation, value: vm.state)
    }

    @ViewBuilder
    private var quickPeek: some View {
        if vm.state == .closed, settings.mediaLiveActivity, music.showQuickPeek {
            MediaQuickPeekView()
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.88))
                        .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
                )
                .offset(y: vm.geometry.notchSize.height + 6)
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: music.showQuickPeek)
        }
    }
}
