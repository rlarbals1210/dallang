import AppKit
import SwiftUI
import Combine

enum NotchState: Equatable {
    case closed
    case open
}

@MainActor
final class NotchViewModel: ObservableObject {
    @Published var state: NotchState = .closed {
        didSet {
            if oldValue != state { NotchAlertCoordinator.shared.setOpen(ObjectIdentifier(self), state == .open) }
        }
    }
    @Published var geometry: NotchGeometry
    /// Pin/lock: while true the open notch never auto-closes.
    @Published var isPinned = false

    let settings: SettingsStore
    let hints = NotchHints()
    @Published private(set) var providerCount = 0

    /// Natural height of the open content, measured by OpenNotchView.
    /// Remembered across launches so the first open is already the right size.
    @Published var fittedOpenHeight: CGFloat? =
        (UserDefaults.standard.object(forKey: "appearance.lastFittedOpenHeight") as? Double).map { CGFloat($0) } {
        didSet {
            if let fittedOpenHeight {
                UserDefaults.standard.set(Double(fittedOpenHeight), forKey: Self.fittedHeightKey)
            }
        }
    }
    static let fittedHeightKey = "appearance.lastFittedOpenHeight"

    /// Height of the black part with the usage and info lines; the cards begin
    /// below it. Nil until measured.
    @Published var statusHeight: CGFloat?

    /// Size of the expanded notch content. Height follows the content
    /// (capped to the screen).
    var openSize: CGSize {
        CGSize(width: NotchWidth.visible(settings.openWidth, providers: providerCount,
                                         screen: geometry.screenFrame.width), height: baseOpenHeight)
    }

    /// Height of the status row + cards.
    var baseOpenHeight: CGFloat {
        // 270: only until the content has been measured for the first time.
        let height = min(max((fittedOpenHeight ?? 270).rounded(.up), 180), geometry.screenFrame.height * 0.85)
        return min(height, maxOpenHeight)
    }

    /// The open notch's rectangle in screen coordinates (centred at the top
    /// of `geometry.screenFrame`). The window itself is taller than this.
    var openNotchScreenRect: CGRect {
        let size = openSize
        let screen = geometry.screenFrame
        return CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height,
                      width: size.width, height: size.height)
    }

    /// The closed notch with its wings, in screen coordinates.
    var closedNotchScreenRect: CGRect {
        let screen = geometry.screenFrame, size = closedSize
        return CGRect(x: screen.midX - geometry.notchSize.width / 2 - leftWingWidth, y: screen.maxY - size.height,
                      width: size.width, height: size.height)
    }

    var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }

    // Screen coordinates run upward, while the drawn shape runs downward.
    static func acceptsPointer(_ point: CGPoint, in rect: CGRect, open: Bool) -> Bool {
        guard rect.contains(point) else { return false }
        let radius: CGFloat = open ? DS.openCornerRadius : 13
        guard point.y < rect.minY + radius,
              point.x < rect.minX + radius || point.x > rect.maxX - radius else { return true }
        let local = CGPoint(x: point.x - rect.minX, y: rect.maxY - point.y)
        return NotchShape(topCornerRadius: 0, bottomCornerRadius: radius)
            .path(in: CGRect(origin: .zero, size: rect.size)).contains(local)
    }

    private var pointerIsOverOpenNotch: Bool {
        Self.acceptsPointer(pointerLocation(), in: openNotchScreenRect, open: true)
    }

    /// Tallest the open notch can get.
    /// The window is always this tall so it never resizes while open — a
    /// resize drew the old frame bottom-anchored for a moment, which looked
    /// like the notch closing and reopening.
    var maxOpenHeight: CGFloat {
        geometry.screenFrame.height * 0.9
    }

    /// Measured widths of the live-activity "wings" flanking the closed notch.
    /// Updated by ClosedNotchView via preference keys.
    @Published var leftWingWidth: CGFloat = 0
    @Published var rightWingWidth: CGFloat = 0

    var closedSize: CGSize {
        CGSize(width: geometry.notchSize.width + leftWingWidth + rightWingWidth,
               height: geometry.notchSize.height)
    }

    private var hoverOpenTask: Task<Void, Never>?
    private var closeTask: Task<Void, Never>?
    private var closedAt = Date.distantPast

    var onStateChange: ((NotchState) -> Void)?

    init(geometry: NotchGeometry, settings: SettingsStore) {
        self.geometry = geometry
        self.settings = settings
        AgentUsageManager.shared.$enabledProviders.map(\.count).removeDuplicates().assign(to: &$providerCount)
    }

    // Dynamic Island–like: a little bounce opening, a quick settle closing.
    static let openAnimation = Animation.spring(response: 0.42, dampingFraction: 0.74)
    static let closeAnimation = Animation.spring(response: 0.3, dampingFraction: 0.92)

    func open() {
        closeTask?.cancel()

        guard state != .open else { return }
        withAnimation(Self.openAnimation) { state = .open }
        onStateChange?(.open)
    }

    func close(after delay: TimeInterval = 0) {
        hoverOpenTask?.cancel()
        closeTask?.cancel()
        guard state != .closed else { return }
        // Asked for by a click: at once. As a task, the next hover event could
        // still call it off, and the notch stayed open over the new window.
        guard delay > 0 else {
            finishClosing()
            return
        }
        closeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            // Delayed = hover-driven. New content can fire a false "pointer
            // left" while the pointer is still on the notch — that closed and
            // reopened it. Wait until the pointer really is outside.
            while let self, !Task.isCancelled, self.state == .open, self.pointerIsOverOpenNotch {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard let self, !Task.isCancelled else { return }
            self.finishClosing()
        }
    }

    private func finishClosing() {
        previewing = false
        hints.dismiss()
        closedAt = Date()
        isPinned = false
        withAnimation(Self.closeAnimation) { state = .closed }
        onStateChange?(.closed)
    }

    func toggle() {
        state == .open ? close() : open()
    }

    func hoverChanged(_ hovering: Bool) {

        guard settings.openOnHover else { return }
        if hovering {
            // While the shape shrinks it can still pass under the pointer: that
            // is not a wish to open it again.
            if Date().timeIntervalSince(closedAt) < 1,
               !closedNotchScreenRect.insetBy(dx: -6, dy: -6).contains(pointerLocation()) { return }
            // Never hover-open while the inline HUD is showing (or being dragged) —
            // expanding would tear the volume/brightness capsule out mid-interaction.
            let peek = SneakPeekCoordinator.shared
            guard !peek.visible, !peek.isInteracting else { return }
            if settings.hapticFeedback {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            hoverOpenTask?.cancel()
            hoverOpenTask = Task { [weak self] in
                guard let self else { return }
                guard !Task.isCancelled else { return }
                // Re-check: the HUD may have appeared in the meantime.
                let peek = SneakPeekCoordinator.shared
                guard !peek.visible, !peek.isInteracting else { return }
                self.open()
            }
        } else {
            hoverOpenTask?.cancel()
        }
    }

    /// The settings window is changing how the open notch looks.
    private var previewing = false

    /// Opens the notch while something about it is being changed, and closes it
    /// a moment later.
    func preview(_ on: Bool, hold: TimeInterval = 1.2) {
        if on {
            previewing = true
            open()
        } else {
            previewing = false
            if !isPinned { close(after: hold) }
        }
    }

    func openNotchHoverChanged(_ hovering: Bool) {

        if hovering {
            cancelPendingClose()
        } else {
            scheduleHoverClose()
        }
    }

    private func scheduleHoverClose() {
        guard state == .open, !isPinned, !previewing else { return }
        close(after: 0.25)
    }

    /// Scrolling on the closed notch: keep it closed.
    func cancelHoverOpen() {
        hoverOpenTask?.cancel()
    }

    func cancelPendingClose() {
        closeTask?.cancel()
    }
}

enum NotchWidth {
    static let maximum: CGFloat = 1200
    static let wideGauge: CGFloat = 124
    static let lockButton: CGFloat = 30

    static func minimum(_ providers: Int) -> CGFloat {
        // Reserve both reset captions even while a provider is loading.
        let pill = 22 + 9 + 2 * wideGauge + 16
        let lock: CGFloat = UserDefaults.standard.bool(forKey: QuickActions.enabledKey) ? lockButton : 0
        let controls: CGFloat = 2 * (12 + 4) + 2 * 6 + 8 + 30
        let gauges = CGFloat(providers) * pill + CGFloat(max(0, providers - 1)) * 28
        return max(520, controls + lock + gauges)
    }

    static func visible(_ saved: CGFloat, providers: Int, screen: CGFloat) -> CGFloat {
        min(screen, maximum, max(minimum(providers), saved))
    }

    static func panelSize(screen: CGSize, maxHeight: CGFloat, padding: CGFloat) -> CGSize {
        CGSize(width: min(screen.width, maximum + 2 * padding), height: maxHeight + padding)
    }
}
