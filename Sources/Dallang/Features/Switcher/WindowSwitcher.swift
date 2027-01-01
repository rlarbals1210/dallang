import AppKit
import SwiftUI

/// ⌘Tab over windows instead of apps: they spread out, the picked one comes
/// forward when ⌘ is let go. Off until chosen in Settings → 기능; while off,
/// macOS shows its own.
@MainActor
final class WindowSwitcher {
    static let shared = WindowSwitcher()
    nonisolated static let enabledKey = "switcher.windows"

    /// From the first ⌘Tab until ⌘ is let go.
    private final class Session {
        /// Steps taken before the windows were found.
        var steps = 0
        var isReady = false
        var isReleased = false
        let began = Date()
        let pointer = NSEvent.mouseLocation
        var work: Task<Void, Never>?
        var watch: Timer?
    }

    private var session: Session?
    private var model = SwitcherModel()
    private var panel: NSPanel?
    private var isShown = false

    private var keys: SwitcherKeys?
    private var starting: Task<Void, Never>?
    private var activations: NSObjectProtocol?
    /// Windows and apps, last used first.
    private var recentWindows: [Int] = []
    private var recentApps: [pid_t] = []

    private init() {}

    /// Follows the switch in the settings.
    func sync() {
        UserDefaults.standard.bool(forKey: Self.enabledKey) ? start() : stop()
        WindowPictures.shared.sync()
    }

    private func start() {
        guard keys == nil, starting == nil else { return }
        starting = Task { [weak self] in
            // Waits for the permission.
            while !Task.isCancelled, let self, !self.listen() {
                try? await Task.sleep(for: .seconds(2))
            }
            self?.starting = nil
        }
        guard activations == nil else { return }
        activations = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { app.map { WindowSwitcher.shared.activated($0.processIdentifier) } }
        }
    }

    private func stop() {
        starting?.cancel()
        starting = nil
        keys?.stop()
        keys = nil
        if let activations { NSWorkspace.shared.notificationCenter.removeObserver(activations) }
        activations = nil
        if let session { end(session) }
        panel?.orderOut(nil)
        panel = nil
        isShown = false
    }

    private func listen() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let keys = SwitcherKeys { action in
            DispatchQueue.main.async { MainActor.assumeIsolated { WindowSwitcher.shared.received(action) } }
        }
        guard keys.start() else { return false }
        self.keys = keys
        return true
    }

    private func activated(_ pid: pid_t) {
        recentApps.removeAll { $0 == pid }
        recentApps.insert(pid, at: 0)
        Task {
            // Its window is in front a moment later.
            try? await Task.sleep(for: .milliseconds(300))
            let front = await Task.detached(priority: .utility) { WindowScene.now().onScreen.first { $0.pid == pid } }.value
            if let front { used(Int(front.number)) }
        }
    }

    private func used(_ window: Int) {
        recentWindows.removeAll { $0 == window }
        recentWindows.insert(window, at: 0)
        if recentWindows.count > 200 { recentWindows.removeLast() }
    }

    // MARK: Keys

    private func received(_ action: SwitcherKeyState.Action) {
        switch action {
        case .step(let step):
            guard let session else { return begin(step) }
            guard session.isReady else {
                session.steps += step
                return
            }
            select(wrapped(model.selected + step))
        case .row(let down):
            guard session?.isReady == true else { return }
            select(SwitcherLayout.neighbour(of: model.selected, in: model.frames, down: down))
        case .finish:
            guard let session else { return }
            session.isReleased = true
            if session.isReady { finish() }
        case .cancel:
            cancel()
        }
    }

    private func wrapped(_ index: Int) -> Int {
        let count = model.items.count
        return count == 0 ? 0 : ((index % count) + count) % count
    }

    private func select(_ index: Int) {
        guard index != model.selected, model.items.indices.contains(index) else { return }
        withAnimation(SettingsMotion.reduced ? nil : .spring(response: 0.28, dampingFraction: 0.72)) { model.selected = index }
    }

    // MARK: Showing

    private func begin(_ step: Int) {
        let session = Session()
        session.steps = step
        self.session = session
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let screen = NSScreen.main ?? NSScreen.screens.first
        session.work = Task { [weak self] in
            let (scene, windows) = await Self.look(at: apps.map(\.processIdentifier))
            guard let self, let screen, self.session === session else { return }
            self.prepare(session, apps, scene, windows, front, screen)
            guard !self.model.items.isEmpty else { return self.end(session) }
            if session.isReleased { return self.finish() }

            let shown = zip(self.model.items, self.model.frames).compactMap { item, frame in item.window.map { ($0, frame.height) } }
            let pictures = Task { await WindowPictures.shared.take(shown) }
            // A quick ⌘Tab goes straight to the last window. Otherwise wait for
            // the pictures, but not for long.
            while self.session === session, !session.isReleased {
                let waited = Date().timeIntervalSince(session.began)
                let missing = self.model.items.contains { $0.window?.place == .here && WindowPictures.shared[$0.id].image == nil }
                if waited > 0.26 || (waited > 0.13 && !missing) { break }
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard self.session === session, !session.isReleased else { return pictures.cancel() }
            self.show(on: screen)
            // Videos start moving once the windows have found their places.
            try? await Task.sleep(for: .milliseconds(450))
            guard self.session === session, !session.isReleased else { return }
            let model = self.model
            LiveWindows.shared.start {
                // The app that is playing, and the window picked.
                let playing = VideoWindows.shared.playing
                let videos = model.items.indices.filter { model.items[$0].app.processIdentifier == playing }.prefix(3)
                return Set(videos).union([model.selected]).sorted().compactMap { index in
                    model.items[index].window.map { ($0, model.frames[index].height) }
                }
            }
        }
        // The release of ⌘ can go unnoticed, for example behind a password field.
        let watch = Timer(timeInterval: 0.15, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) else { return }
                WindowSwitcher.shared.keys?.end()
                WindowSwitcher.shared.received(.finish)
            }
        }
        RunLoop.main.add(watch, forMode: .common)
        session.watch = watch
    }

    /// All apps at once, so a slow one costs only its own time.
    private nonisolated static func look(at pids: [pid_t]) async -> (WindowScene, [pid_t: [AppWindow]]) {
        await Task.detached(priority: .userInitiated) {
            let scene = WindowScene.now()
            let windows = await withTaskGroup(of: (pid_t, [AppWindow]).self) { group in
                for pid in pids { group.addTask { (pid, AppWindows.list(pid, in: scene, patience: 0.15)) } }
                var all: [pid_t: [AppWindow]] = [:]
                for await (pid, found) in group { all[pid] = found }
                return all
            }
            return (scene, windows)
        }.value
    }

    private func prepare(_ session: Session, _ apps: [NSRunningApplication], _ scene: WindowScene,
                         _ windows: [pid_t: [AppWindow]], _ front: pid_t?, _ screen: NSScreen) {
        var items: [Int: SwitcherItem] = [:], ids: [Int] = [], empty: [SwitcherItem] = []
        for app in apps {
            let name = app.localizedName ?? "", found = windows[app.processIdentifier] ?? []
            if found.isEmpty {
                empty.append(SwitcherItem(id: -Int(app.processIdentifier) * 100 - 99, app: app, window: nil, title: name, icon: app.icon))
            }
            for window in found where items[window.id] == nil {
                items[window.id] = SwitcherItem(id: window.id, app: app, window: window, title: window.title.isEmpty ? name : window.title, icon: app.icon)
                ids.append(window.id)
            }
        }
        let onScreen = scene.onScreen.map { Int($0.number) }
        let current = scene.onScreen.first { $0.pid == front && items[Int($0.number)] != nil }.map { Int($0.number) }
        let ordered = SwitcherLayout.order(ids, recent: recentWindows, onScreen: onScreen, current: current).compactMap { items[$0] }
        empty.sort { (recentApps.firstIndex(of: $0.app.processIdentifier) ?? .max) < (recentApps.firstIndex(of: $1.app.processIdentifier) ?? .max) }

        // From the top left, like the windows' own frames.
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - screen.frame.maxY
        let area = CGRect(origin: .zero, size: screen.frame.size)
        let model = SwitcherModel()
        model.items = ordered + empty
        model.size = area.size
        model.frames = SwitcherLayout.spread(model.items.map { $0.window?.size ?? CGSize(width: 420, height: 420) },
                                             in: area.insetBy(dx: area.width * 0.06, dy: area.height * 0.09))
        model.origins = model.items.map { item in
            guard let window = item.window, window.place == .here else { return nil }
            return window.frame.offsetBy(dx: -screen.frame.minX, dy: -top)
        }
        WindowPictures.shared.forget(allBut: scene.numbers)
        self.model = model
        // Nothing in use, for example on the desktop: the first step is the last window used.
        let first = current == nil && session.steps > 0 ? -1 : 0
        model.selected = wrapped(first + session.steps)
        session.isReady = true
    }

    private func show(on screen: NSScreen) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let host = FirstClickView(rootView: SwitcherView(model: model, hover: { [weak self] in self?.hovered($0) }, choose: { [weak self] index in
            self?.select(index)
            self?.keys?.end()
            self?.finish()
        }, cancel: { [weak self] in
            self?.keys?.end()
            self?.cancel()
        }))
        host.sizingOptions = []
        host.safeAreaRegions = [] // the notch and the menu bar don't push it down
        panel.contentView = host
        panel.setFrame(screen.frame, display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        isShown = true
        // After the windows have been drawn where they really are.
        let model = model
        DispatchQueue.main.async {
            withAnimation(SettingsMotion.reduced ? .easeOut(duration: 0.12) : .spring(response: 0.36, dampingFraction: 0.82)) {
                if model.phase == .gathered { model.phase = .spread }
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = .popUpMenu
        return panel
    }

    /// Pictures that appear under a resting pointer don't count.
    private func hovered(_ index: Int) {
        guard let session, model.phase == .spread else { return }
        let now = NSEvent.mouseLocation
        guard hypot(now.x - session.pointer.x, now.y - session.pointer.y) > 4 else { return }
        select(index)
    }

    // MARK: Closing

    private func finish() {
        guard let session else { return }
        end(session)
        guard model.items.indices.contains(model.selected) else { return close(as: .gathered) }
        let item = model.items[model.selected]
        close(as: .chosen)
        if let window = item.window {
            used(window.id)
            Task.detached(priority: .userInitiated) { await AppWindows.raise(window, of: item.app) }
        } else {
            Task.detached(priority: .userInitiated) { AppWindows.bringForward(item.app) }
        }
    }

    private func cancel() {
        guard let session else { return }
        end(session)
        close(as: .gathered)
    }

    private func end(_ session: Session) {
        session.watch?.invalidate()
        session.work?.cancel()
        LiveWindows.shared.stop()
        if self.session === session { self.session = nil }
    }

    private func close(as phase: SwitcherModel.Phase) {
        guard isShown, let panel else { return }
        isShown = false
        withAnimation(SettingsMotion.reduced ? .easeOut(duration: 0.1) : .spring(response: 0.27, dampingFraction: 0.9)) { model.phase = phase }
        Task {
            // The picture lands on the window itself, then lets it through.
            try? await Task.sleep(for: .milliseconds(SettingsMotion.reduced ? 60 : 210))
            guard !isShown else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.09
                panel.animator().alphaValue = 0
            } completionHandler: {
                MainActor.assumeIsolated {
                    guard !WindowSwitcher.shared.isShown else { return }
                    panel.orderOut(nil)
                    panel.contentView = nil
                }
            }
        }
    }
}
