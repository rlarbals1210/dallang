import AppKit
import SwiftUI

/// The window around `PermissionSetupView`. Shown once by itself, later from
/// Settings → 권한.
@MainActor
final class PermissionSetupWindow: NSObject, NSWindowDelegate {
    static let shared = PermissionSetupWindow()
    private static let shownKey = "setup.permissionsShown"

    private var window: NSWindow?
    private var setup: PermissionSetup?
    private var fresh = false

    /// Call before anything reads the settings. A new Mac must not be asked
    /// for the Downloads folder before the screen has explained why.
    func prepare() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.shownKey) else { return }
        // Written by the versions before this screen existed.
        fresh = defaults.object(forKey: "layout.ccRadiusMigrated") == nil
        if fresh, defaults.object(forKey: "awake.autoDownloads") == nil {
            defaults.set(false, forKey: "awake.autoDownloads")
        }
    }

    func showOnce() {
        guard !UserDefaults.standard.bool(forKey: Self.shownKey) else { return }
        show()
    }

    func show() {
        UserDefaults.standard.set(true, forKey: Self.shownKey)
        if let window {
            bringForward(window)
            return
        }
        let setup = PermissionSetup(fresh: fresh)
        fresh = false
        let view = PermissionSetupView(setup: setup) { [weak self] in self?.window?.close() }
        let host = NSHostingController(rootView: view)
        host.safeAreaRegions = [] // the view leaves room for the title bar itself
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        window.title = "Dallang 권한"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        self.setup = setup
        bringForward(window)
    }

    private func bringForward(_ window: NSWindow) {
        // Dallang has no Dock icon; without this the window opens behind the app in use.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        setup?.cancel()
        setup = nil
        window = nil
    }
}

struct PermissionSetupView: View {
    @ObservedObject var setup: PermissionSetup
    let close: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            header
            VStack(spacing: 0) {
                ForEach(PermissionItem.firstRun) { item in
                    PermissionRow(item: item, setup: setup)
                    if item != PermissionItem.firstRun.last {
                        Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1).padding(.leading, 46)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
            footer
        }
        .padding(.horizontal, 26)
        .padding(.top, 36)
        .padding(.bottom, 22)
        .frame(width: 460)
        .foregroundStyle(.white)
        .background(VisualEffectBackground())
        .toggleStyle(NotchSwitchStyle())
        .animation(SettingsMotion.bounce, value: setup.started)
        .animation(SettingsMotion.bounce, value: setup.finished)
        .task {
            // Notices switches flipped in System Settings while this is open.
            while !Task.isCancelled {
                await setup.refresh()
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            Text(setup.finished ? "준비됐어요!" : "달랑을 시작해 볼까요?")
                .font(.system(size: 20, weight: .bold))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var subtitle: String {
        if setup.finished { return "노치에 마우스를 올려 보세요. 언제든 설정에서 바꿀 수 있어요." }
        if setup.started { return "macOS가 하나씩 물어봐요. 뜨는 창에서 허용을 눌러 주세요." }
        return "쓰고 싶은 것만 켜 두면 필요한 권한을 이어서 물어봐요."
    }

    private var footer: some View {
        HStack {
            if !setup.finished {
                Button(setup.started ? "닫기" : "나중에", action: close)
                    .buttonStyle(SettingsButtonStyle())
            }
            Spacer()
            if setup.finished {
                Button("완료", action: close)
                    .buttonStyle(SettingsButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            } else if setup.started {
                ProgressView().controlSize(.small)
            } else {
                Button("한 번에 허용") { setup.allowAll() }
                    .buttonStyle(SettingsButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .frame(height: 26)
    }
}

private struct PermissionRow: View {
    let item: PermissionItem
    @ObservedObject var setup: PermissionSetup

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(item.color.gradient))
                .accessibilityHidden(true)
            if setup.started {
                texts.frame(maxWidth: .infinity, alignment: .leading)
                result
            } else {
                Toggle(isOn: wanted) { texts }
            }
        }
        .padding(.vertical, 9)
        .animation(SettingsMotion.bounce, value: setup.status(item))
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(item.title).font(.system(size: 13, weight: .semibold))
                if !setup.started, setup.status(item) == .allowed {
                    Text("허용됨").font(.system(size: 10, weight: .medium)).foregroundStyle(.green)
                }
            }
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var detail: String {
        guard setup.started, setup.wanted.contains(item) else { return item.reason }
        return item.hint(setup.status(item)) ?? item.reason
    }

    @ViewBuilder
    private var result: some View {
        if !setup.wanted.contains(item) {
            Text("안 씀").font(.system(size: 11)).foregroundStyle(.tertiary)
        } else {
            switch setup.status(item) {
            case .allowed:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.green)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
                    .accessibilityLabel("허용됨")
            case .asking:
                ProgressView().controlSize(.small)
            case .denied, .needsSwitch:
                Button("설정 열기", action: openSettings).buttonStyle(SettingsButtonStyle()).font(.system(size: 11))
            case .notAsked:
                Image(systemName: "circle.dotted").foregroundStyle(.tertiary).accessibilityLabel("아직 묻지 않음")
            }
        }
    }

    private var wanted: Binding<Bool> {
        Binding(get: { setup.wanted.contains(item) },
                set: { on in if on { setup.wanted.insert(item) } else { setup.wanted.remove(item) } })
    }

    private func openSettings() {
        guard let url = URL(string: item.settingsLink) else { return }
        NSWorkspace.shared.open(url)
    }
}
