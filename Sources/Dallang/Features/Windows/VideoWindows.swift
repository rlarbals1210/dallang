import AppKit
import Combine

/// Lets a playing video go on in previews while its window can't be seen. A
/// browser stops drawing as soon as macOS tells it that the window is hidden, so
/// macOS is asked not to tell it. That has to happen while the window is still
/// visible, and it costs battery: only for the app that is playing, and only
/// while the Dock preview or ⌘Tab is on.
@MainActor
final class VideoWindows {
    static let shared = VideoWindows()
    /// Windows and their apps, to put back after a crash.
    private static let keptKey = "windows.keptVideo"

    private var kept: [CGWindowID: pid_t] = [:]
    private var changes: Set<AnyCancellable> = []
    private var checking: Task<Void, Never>?

    private init() {}

    /// The app whose sound or video macOS shows as playing, or paused.
    var playing: pid_t? {
        guard let playback = MusicManager.shared.playback, playback.hasContent, let app = playback.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.processIdentifier
    }

    func keeps(_ window: CGWindowID) -> Bool { kept[window] != nil }

    func start() {
        let left = UserDefaults.standard.dictionary(forKey: Self.keptKey) as? [String: Int] ?? [:]
        if !left.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.keptKey)
            Task.detached(priority: .utility) {
                for window in WindowScene.now().listed where left[String(window.number)] == Int(window.pid) {
                    _ = Desktops.setHiddenNotices(window.number, true)
                }
            }
        }
        sync()
    }

    private var isWanted: Bool {
        [DockPreview.enabledKey, WindowSwitcher.enabledKey].contains { UserDefaults.standard.bool(forKey: $0) }
    }

    /// Follows the switches in the settings.
    func sync() {
        guard isWanted else {
            changes = []
            checking?.cancel()
            checking = nil
            release { _ in true }
            return
        }
        guard changes.isEmpty else { return }
        MusicManager.shared.$playback.map { $0?.hasContent == true ? $0?.bundleIdentifier : nil }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.check() }
            .store(in: &changes)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.check() }
                .store(in: &changes)
        }
        check()
    }

    func shutdown() { release { _ in true } }

    /// Looks for windows of the playing app that can be seen.
    private func check() {
        let playing = playing
        release { $0 != playing }
        checking?.cancel()
        guard let playing, isWanted else { return }
        checking = Task {
            // Seen twice, a second apart: the app must have heard that its window
            // is visible, or it would stay blank when the user comes back to it.
            var before: Set<CGWindowID> = []
            for _ in 0..<2 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                let seen = await Task.detached(priority: .utility) { WindowScene.now().seen(of: playing) }.value
                guard !Task.isCancelled else { return }
                for window in before.intersection(seen) where kept[window] == nil && Desktops.setHiddenNotices(window, false) {
                    kept[window] = playing
                }
                before = seen
            }
            remember()
        }
    }

    private func release(_ isDone: (pid_t) -> Bool) {
        let done = kept.filter { isDone($0.value) }
        guard !done.isEmpty else { return }
        for window in done.keys {
            _ = Desktops.setHiddenNotices(window, true)
            kept[window] = nil
        }
        remember()
    }

    private func remember() {
        let list = Dictionary(uniqueKeysWithValues: kept.map { (String($0.key), Int($0.value)) })
        UserDefaults.standard.set(list.isEmpty ? nil : list, forKey: Self.keptKey)
    }
}

extension WindowScene {
    /// An app's windows on the screen that aren't covered.
    func seen(of pid: pid_t) -> Set<CGWindowID> {
        Set(onScreen.indices.filter { index in
            onScreen[index].pid == pid && Self.isSeen(onScreen[index].frame, under: onScreen[..<index].map(\.frame))
        }.map { onScreen[$0].number })
    }

    /// Some of it is left between the windows in front of it.
    static func isSeen(_ frame: CGRect, under others: [CGRect]) -> Bool {
        for row in 1...7 {
            for column in 1...7 {
                let point = CGPoint(x: frame.minX + frame.width * CGFloat(column) / 8, y: frame.minY + frame.height * CGFloat(row) / 8)
                if !others.contains(where: { $0.contains(point) }) { return true }
            }
        }
        return false
    }
}
