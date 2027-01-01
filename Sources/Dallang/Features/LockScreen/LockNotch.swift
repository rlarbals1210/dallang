import AppKit
import SwiftUI

/// A padlock beside the camera while the Mac is locked; it turns into a check
/// mark when the Mac is unlocked. In windows of its own, which show nothing else:
/// the notch itself stays under the lock screen. Should macOS not let it over the
/// lock screen, the check mark can still be seen on the desktop.
@MainActor
final class LockNotch {
    static let shared = LockNotch()
    nonisolated static let enabledKey = "closedNotch.lock"

    private let model = LockNotchModel()
    private var panels: [NSPanel] = []
    private var ending: Task<Void, Never>?
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        let messages = DistributedNotificationCenter.default()
        messages.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LockNotch.shared.locked() }
        }
        messages.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LockNotch.shared.unlocked() }
        }
        // macOS can drop the windows from their layer while the display sleeps,
        // and the displays can be others afterwards.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { LockNotch.shared.hold() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { LockNotch.shared.screensChanged() }
        }
    }

    private func locked() {
        ending?.cancel()
        guard UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true else { return close() }
        model.isShown = false
        model.isOpen = false
        show()
        DispatchQueue.main.async { self.model.isShown = true }
    }

    private func unlocked() {
        guard !panels.isEmpty else { return }
        hold()
        model.isOpen = true
        ending?.cancel()
        ending = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(1_700))
                self?.model.isShown = false
                try await Task.sleep(for: .milliseconds(450))
            } catch { return }
            self?.close()
        }
    }

    private func screensChanged() {
        guard !model.isOpen, !panels.isEmpty else { return }
        show()
    }

    private func show() {
        close()
        for screen in NSScreen.screens where screen.safeAreaInsets.top > 0 {
            let notch = NotchGeometry.forScreen(screen).notchSize, wing = LockNotchView.wing
            let frame = CGRect(x: screen.frame.midX - notch.width / 2 - wing, y: screen.frame.maxY - notch.height,
                               width: notch.width + wing, height: notch.height)
            let panel = NotchPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.level = .screenSaver
            panel.contentView = NSHostingView(rootView: LockNotchView(model: model, notch: notch))
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        hold()
    }

    private func hold() {
        for panel in panels where panel.windowNumber > 0 {
            _ = Desktops.holdStill(CGWindowID(panel.windowNumber), in: .overLockScreen)
        }
    }

    private func close() {
        for panel in panels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panels = []
    }
}

@MainActor
final class LockNotchModel: ObservableObject {
    /// The notch has grown to make room for it.
    @Published var isShown = false
    /// Stays until the next lock, so nothing is undone while it goes away.
    @Published var isOpen = false
}

private struct LockNotchView: View {
    static let wing: CGFloat = 37
    @ObservedObject var model: LockNotchModel
    let notch: CGSize

    var body: some View {
        let shown = model.isShown
        ZStack(alignment: .trailing) {
            NotchShape(topCornerRadius: 0, bottomCornerRadius: 13)
                .fill(Color.black)
                .frame(width: notch.width + (shown ? Self.wing : 0))
            mark
                .frame(width: 20)
                .padding(.trailing, notch.width + 6)
                .opacity(shown ? 1 : 0)
        }
        .frame(width: notch.width + Self.wing, height: notch.height, alignment: .trailing)
        .animation(SettingsMotion.reduced ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.72), value: shown)
        .accessibilityHidden(true) // macOS says it itself
    }

    /// The padlock shrinks away, then a ring and a check are drawn in its place.
    private var mark: some View {
        let open = model.isOpen
        let line = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
        return ZStack {
            Image(systemName: "lock.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .scaleEffect(open ? 0.5 : 1)
                .opacity(open ? 0 : 1)
                .animation(.easeOut(duration: 0.16), value: open)
            Circle()
                .trim(from: 0, to: open ? 1 : 0)
                .stroke(Color(nsColor: .systemGreen), style: line)
                .rotationEffect(.degrees(-90))
                .animation(Self.drawing(after: 0.12, for: 0.42), value: open)
            CheckShape()
                .trim(from: 0, to: open ? 1 : 0)
                .stroke(Color(nsColor: .systemGreen), style: line)
                .animation(Self.drawing(after: 0.5, for: 0.2), value: open)
        }
        .frame(width: 15, height: 15)
    }

    private static func drawing(after delay: Double, for duration: Double) -> Animation? {
        SettingsMotion.reduced ? nil : .easeInOut(duration: duration).delay(delay)
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.29, y: rect.minY + rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.67))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY + rect.height * 0.36))
        return path
    }
}
