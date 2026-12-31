import AppKit
import SwiftUI

/// Dark mode and the lock screen, for the small buttons in the open notch. macOS offers no public call for either;
/// a button whose call is missing isn't shown.
@MainActor
final class QuickActions: ObservableObject {
    static let shared = QuickActions()
    nonisolated static let enabledKey = "controls.quickButtons"

    @Published private(set) var isDark = QuickActions.systemIsDark

    private typealias SetDark = @convention(c) (Bool) -> Void
    private typealias Lock = @convention(c) () -> Int32
    private let setDark: SetDark?
    private let lock: Lock?

    private init() {
        func call(_ library: String, _ name: String) -> UnsafeMutableRawPointer? {
            dlopen("/System/Library/PrivateFrameworks/\(library).framework/\(library)", RTLD_LAZY).flatMap { dlsym($0, name) }
        }
        setDark = call("SkyLight", "SLSSetAppearanceThemeLegacy").map { unsafeBitCast($0, to: SetDark.self) }
        lock = call("login", "SACLockScreenImmediate").map { unsafeBitCast($0, to: Lock.self) }
        // Also when it is changed in System Settings, or by the time of day.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { QuickActions.shared.isDark = QuickActions.systemIsDark }
        }
    }

    private static var systemIsDark: Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    var canSwitchDark: Bool { setDark != nil }
    var canLock: Bool { lock != nil }

    func toggleDark() { setDark?(!Self.systemIsDark) }
    func lockScreen() { _ = lock?() }
}

/// Beside the gear.
struct LockButton: View {
    @AppStorage(QuickActions.enabledKey) private var shown = false
    @ObservedObject private var actions = QuickActions.shared

    var body: some View {
        if shown, actions.canLock {
            Button { actions.lockScreen() } label: {
                Image(systemName: "lock")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .frame(width: NotchWidth.lockButton, height: 30)
            }
            .buttonStyle(.notch)
            .notchHelp("화면을 바로 잠가요.")
            .accessibilityLabel("화면 잠금")
        }
    }
}

/// Closed notch: always there while the microphones are off.
struct MicrophoneClosedIndicator: View {
    var body: some View {
        Image(systemName: "mic.slash.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color(nsColor: .systemRed))
            .frame(width: 16, height: 18)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .accessibilityLabel("마이크 꺼짐")
    }
}
