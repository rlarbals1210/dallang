import SwiftUI

/// Left wing: SF Symbol for the current HUD type (speaker / sun / mute variants).
struct HUDWingLeftView: View {
    @ObservedObject private var peek = SneakPeekCoordinator.shared
    @ObservedObject private var volumeManager = HUDVolumeManager.shared
    /// Closed notch: size the wing here, where the mute state is observed,
    /// so "음소거" never lands in a wing that is still icon-wide.
    private let sizesItself: Bool

    init(sizesItself: Bool = false) {
        self.sizesItself = sizesItself
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 20, alignment: .center)
                .contentTransition(.symbolEffect(.replace))
            // Icon + bar only (no exact number); a word only when muted.
            if showsMutedState {
                Text("음소거")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 12)
        .frame(width: sizesItself ? (showsMutedState ? 78 : 40) : nil, alignment: .leading)
        .animation(.easeOut(duration: 0.15), value: symbolName)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: showsMutedState)
    }

    private var showsMutedState: Bool {
        volumeManager.isMuted && peek.type != .brightness
    }

    private var symbolName: String {
        switch peek.type {
        case .brightness:
            return peek.value < 0.35 ? "sun.min.fill" : "sun.max.fill"
        case .volume, .mute:
            if showsMutedState { return "speaker.slash.fill" }
            return volumeSymbol(for: peek.value)
        }
    }

    private var label: String {
        switch peek.type {
        case .brightness: return "밝기"
        case .volume: return showsMutedState ? "음소거" : "볼륨"
        case .mute: return showsMutedState ? "음소거" : "볼륨"
        }
    }

    private func volumeSymbol(for value: Float) -> String {
        switch value {
        case ..<0.01: return "speaker.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }
}

/// Right wing: draggable progress capsule. Dragging writes the new value back
/// through `HUDVolumeManager` / `HUDBrightnessManager`.
struct HUDWingRightView: View {
    @ObservedObject private var peek = SneakPeekCoordinator.shared
    @ObservedObject private var volumeManager = HUDVolumeManager.shared

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.2))
                Capsule()
                    .fill(.white.opacity(isDimmed ? 0.4 : 1))
                    .frame(width: width * CGFloat(min(max(peek.value, 0), 1)))
            }
            .frame(height: barHeight)
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        peek.beginInteraction()
                        let fraction = Float(min(max(drag.location.x / width, 0), 1))
                        apply(fraction)
                    }
                    .onEnded { _ in
                        peek.endInteraction()
                    }
            )
            .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.9), value: peek.value)
        }
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .onDisappear { if peek.isInteracting { peek.endInteraction() } }
    }

    private var barHeight: CGFloat {
        peek.isInteracting ? 6 : 4
    }

    private var isDimmed: Bool {
        volumeManager.isMuted && peek.type != .brightness
    }

    private func apply(_ fraction: Float) {
        switch peek.type {
        case .volume, .mute:
            if volumeManager.isMuted, fraction > 0 {
                volumeManager.setMuted(false, source: .internalControl)
            }
            volumeManager.setVolume(fraction, source: .internalControl)
        case .brightness:
            HUDBrightnessManager.shared.setBrightness(fraction)
        }
        peek.updateValue(fraction)
    }
}
