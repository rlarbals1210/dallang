import AppKit
import SwiftUI

/// The pages of the settings window.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, features, notch, alerts, ai, awake, dock, switcher, permissions, about

    /// How the sidebar lists them; a gap between the groups.
    /// `dock` and `switcher`: only while those features are on.
    static func groups(dock: Bool, switcher: Bool) -> [[SettingsPane]] {
        [[.general, .features], [.notch, .alerts, .ai, .awake] + (dock ? [.dock] : []) + (switcher ? [.switcher] : []), [.permissions, .about]]
    }

    /// False for the page of a feature that is off.
    var isListed: Bool {
        let defaults = UserDefaults.standard
        return Self.groups(dock: defaults.bool(forKey: DockPreview.enabledKey), switcher: defaults.bool(forKey: WindowSwitcher.enabledKey))
            .joined().contains(self)
    }

    var id: String { rawValue }

    var koName: String {
        switch self {
        case .general: return "일반"
        case .features: return "기능"
        case .notch: return "노치"
        case .alerts: return "알림"
        case .ai: return "AI"
        case .awake: return "잠자기 방지"
        case .dock: return "Dock 미리보기"
        case .switcher: return "⌘Tab 창 전환"
        case .permissions: return "권한"
        case .about: return "정보"
        }
    }

    /// System Settings–style colored badge behind the icon.
    var badgeColor: Color {
        switch self {
        case .general: return Color(nsColor: .systemGray)
        case .features: return Color(nsColor: .systemGreen)
        case .notch: return Color(nsColor: .systemBlue)
        case .alerts: return Color(nsColor: .systemRed)
        case .ai: return Color(nsColor: .systemPurple)
        case .awake: return Color(nsColor: .systemBrown)
        case .dock: return Color(nsColor: .systemGray)
        case .switcher: return Color(nsColor: .systemPurple)
        case .permissions: return Color(nsColor: .systemOrange)
        case .about: return Color(nsColor: .systemTeal)
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape.fill"
        case .features: return "switch.2"
        case .notch: return "rectangle.topthird.inset.filled"
        case .alerts: return "bell.badge.fill"
        case .ai: return "sparkles"
        case .awake: return "cup.and.saucer.fill"
        case .dock: return "dock.rectangle"
        case .switcher: return "macwindow.on.rectangle"
        case .permissions: return "hand.raised.fill"
        case .about: return "info"
        }
    }
}

/// Settings in a window of their own: not everything here is about the notch,
/// and the notch can be watched while it is being changed.
@MainActor
final class SettingsWindow: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private static let lastPaneKey = "settings.lastPane"

    /// Where the user left off.
    @Published var pane: SettingsPane {
        didSet { UserDefaults.standard.set(pane.rawValue, forKey: Self.lastPaneKey) }
    }

    private var window: NSWindow?

    private override init() {
        let last = SettingsPane(rawValue: UserDefaults.standard.string(forKey: Self.lastPaneKey) ?? "") ?? .general
        pane = last.isListed ? last : .features
        super.init()
    }

    func show(_ pane: SettingsPane? = nil) {
        if let pane {
            self.pane = pane
        } else if AppUpdater.shared.newVersion != nil {
            self.pane = .about // an update is waiting there
        }
        let window = self.window ?? makeWindow()
        self.window = window
        // Dallang has no Dock icon; without this the window opens behind the app in use.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: SettingsWindowView(window: self)
            .environmentObject(SettingsStore.shared))
        host.safeAreaRegions = [] // the view leaves room for the title bar itself
        host.sizingOptions = [] // the user sizes the window, not the page shown in it
        let window = ClosableWindow(contentRect: .zero,
                                    styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        window.contentViewController = host
        window.contentMinSize = NSSize(width: 660, height: 460)
        window.setContentSize(NSSize(width: 740, height: 560))
        window.title = "Dallang 설정"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("DallangSettings")
        return window
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

/// ⌘W normally comes from an app's menu, which Dallang doesn't have.
private final class ClosableWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let keys = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // By key, not letter: with Korean input the letter is ㅈ.
        if keys == .command, event.keyCode == 13 {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct SettingsWindowView: View {
    @ObservedObject var window: SettingsWindow
    @ObservedObject private var updater = AppUpdater.shared
    @AppStorage(DockPreview.enabledKey) private var usesDock = false
    @AppStorage(WindowSwitcher.enabledKey) private var usesSwitcher = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
            page
        }
        .foregroundStyle(.white)
        .background(VisualEffectBackground())
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(SettingsPane.groups(dock: usesDock, switcher: usesSwitcher), id: \.self) { group in
                VStack(spacing: 2) {
                    ForEach(group) { row($0) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 44) // below the window's own buttons
        .padding(.bottom, 12)
        .frame(width: 176)
        .background(Color.black.opacity(0.18))
    }

    private func row(_ pane: SettingsPane) -> some View {
        let chosen = window.pane == pane
        return Button { window.pane = pane } label: {
            HStack(spacing: 9) {
                SettingsBadge(symbol: pane.systemImage, color: pane.badgeColor, size: 20)
                Text(pane.koName).font(.system(size: 13, weight: chosen ? .semibold : .regular))
                Spacer(minLength: 0)
                if pane == .about, updater.newVersion != nil {
                    Circle().fill(Color(nsColor: .systemBlue)).frame(width: 7, height: 7)
                        .accessibilityLabel("새 버전 있음")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(chosen ? 0.15 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(window.pane.koName)
                .font(.system(size: 20, weight: .bold))
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            SettingsPaneContent(pane: window.pane)
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .font(.system(size: 13))
                .toggleStyle(NotchSwitchStyle())
                .buttonStyle(SettingsButtonStyle())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(window.pane)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// White symbol on a small colored square.
struct SettingsBadge: View {
    let symbol: String
    let color: Color
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(color.gradient))
            .accessibilityHidden(true)
    }
}

struct SettingsPaneContent: View {
    let pane: SettingsPane

    var body: some View {
        switch pane {
        case .general: GeneralSettingsView()
        case .features: FeatureSettingsView()
        case .notch: NotchSettingsView()
        case .alerts: AlertSettingsView()
        case .ai: AISettingsView()
        case .awake: AwakeSettingsView()
        case .dock: DockSettingsView()
        case .switcher: SwitcherSettingsView()
        case .permissions: PermissionSettingsView()
        case .about: AboutSettingsView()
        }
    }
}
