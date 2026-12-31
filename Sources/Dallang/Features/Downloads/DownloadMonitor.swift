import AppKit
import Combine
import SwiftUI

struct DownloadItem: Equatable, Identifiable {
    /// The name the file will have when it is complete.
    let name: String
    let received: Int64
    /// 0...1; nil when the browser doesn't say how big the file is.
    let fraction: Double?

    var id: String { name }

    var progressText: String {
        if let fraction { return "\(Int((fraction * 100).rounded(.down)))%" }
        return ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
    }
}

/// Puts together what is lying in the Downloads folder and what the browsers
/// report to macOS (the same progress Finder shows).
enum DownloadList {
    struct Partial: Equatable, Sendable {
        let file: String
        let size: Int64
    }

    struct Reported: Equatable {
        let file: String
        let received: Int64
        let total: Int64
    }

    /// Chrome-like browsers, Safari, Firefox.
    private static let endings: Set<String> = ["crdownload", "download", "part", "partial"]

    /// Nil when it isn't a file still being downloaded.
    static func finalName(_ file: String) -> String? {
        let parts = file as NSString
        guard endings.contains(parts.pathExtension.lowercased()), !parts.deletingPathExtension.isEmpty else { return nil }
        return parts.deletingPathExtension
    }

    /// Until the user picks a name Chrome calls it "Unconfirmed 123456".
    static func isUnnamed(_ name: String) -> Bool { name.hasPrefix("Unconfirmed ") }

    static func merge(partials: [Partial], reported: [Reported]) -> [DownloadItem] {
        var items = reported.map { report in
            DownloadItem(name: finalName(report.file) ?? report.file, received: report.received,
                         fraction: report.total > 0 ? min(max(Double(report.received) / Double(report.total), 0), 1) : nil)
        }
        for partial in partials {
            guard let name = finalName(partial.file), !items.contains(where: { $0.name == name }) else { continue }
            if isUnnamed(name) {
                // Most likely one of the reported ones, not yet renamed.
                guard reported.isEmpty else { continue }
                items.append(DownloadItem(name: "이름을 정하는 중", received: partial.size, fraction: nil))
            } else {
                items.append(DownloadItem(name: name, received: partial.size, fraction: nil))
            }
        }
        return items
    }
}

/// Files being downloaded into the Downloads folder. Off until chosen in
/// Settings → 기능; idle while nothing is being downloaded.
@MainActor
final class DownloadMonitor: ObservableObject {
    static let shared = DownloadMonitor()
    static let enabledKey = "downloads.showProgress"

    /// Newest first.
    @Published private(set) var items: [DownloadItem] = []
    @Published private(set) var folderDenied = false

    private var watcher: DispatchSourceFileSystemObject?
    private var subscription: Any?
    private var progresses: [UUID: Progress] = [:]
    private var timer: Timer?
    private var scanning = false
    private var scanAgain = false
    /// When a name first showed up in the list.
    private var firstSeen: [String: Date] = [:]
    private var watched: [String: Watched] = [:]

    private struct Watched {
        var size: Int64
        let found: Date
        /// Nil until it grows: it may have been left behind long ago.
        var grew: Date?
    }

    private init() {}

    private nonisolated static var folder: URL? {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    }

    /// Follows the switch in the settings.
    func sync() {
        UserDefaults.standard.bool(forKey: Self.enabledKey) ? start() : stop()
    }

    private func start() {
        guard watcher == nil, let folder = Self.folder else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else {
            folderDenied = true
            return
        }
        // A new or renamed file, not every byte written.
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { DownloadMonitor.shared.scan() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
        subscription = Progress.addSubscriber(forFileURL: folder) { progress in
            let id = UUID()
            DispatchQueue.main.async { MainActor.assumeIsolated { DownloadMonitor.shared.add(progress, id) } }
            return { DispatchQueue.main.async { MainActor.assumeIsolated { DownloadMonitor.shared.remove(id) } } }
        }
        scan()
    }

    private func stop() {
        watcher?.cancel()
        watcher = nil
        if let subscription { Progress.removeSubscriber(subscription) }
        subscription = nil
        progresses = [:]
        timer?.invalidate()
        timer = nil
        firstSeen = [:]
        watched = [:]
        folderDenied = false
        if !items.isEmpty { items = [] }
    }

    private func add(_ progress: Progress, _ id: UUID) {
        guard watcher != nil else { return }
        progresses[id] = progress
        scan()
    }

    private func remove(_ id: UUID) {
        progresses[id] = nil
        scan()
    }

    private func scan() {
        guard watcher != nil else { return }
        guard !scanning else {
            scanAgain = true
            return
        }
        scanning = true
        let known = items.map(\.name)
        Task {
            let found = await Task.detached(priority: .utility) { Self.look(for: known) }.value
            scanning = false
            guard watcher != nil else { return }
            folderDenied = found == nil
            if let found { update(found.partials, finished: found.finished) }
            if scanAgain {
                scanAgain = false
                scan()
            }
        }
    }

    /// Nil when macOS doesn't let Dallang into the folder.
    private nonisolated static func look(for known: [String]) -> (partials: [DownloadList.Partial], finished: Set<String>)? {
        let files = FileManager.default
        guard let folder, let names = try? files.contentsOfDirectory(atPath: folder.path) else { return nil }
        let partials = names.filter { DownloadList.finalName($0) != nil }.map { name in
            DownloadList.Partial(file: name, size: size(folder.appendingPathComponent(name)))
        }
        return (partials, Set(known).intersection(names))
    }

    /// Safari's ".download" is a folder with the file inside.
    private nonisolated static func size(_ url: URL) -> Int64 {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: url.path, isDirectory: &isFolder) else { return 0 }
        func bytes(_ path: String) -> Int64 { ((try? files.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0 }
        guard isFolder.boolValue else { return bytes(url.path) }
        return ((try? files.contentsOfDirectory(atPath: url.path)) ?? []).reduce(0) { $0 + bytes(url.appendingPathComponent($1).path) }
    }

    private func update(_ partials: [DownloadList.Partial], finished: Set<String>) {
        let now = Date()
        let before = watched
        watched = [:]
        for partial in partials {
            var file = before[partial.file] ?? Watched(size: partial.size, found: now)
            if file.size != partial.size {
                file.size = partial.size
                file.grew = now
            }
            watched[partial.file] = file
        }
        let live = partials.filter { now.timeIntervalSince(watched[$0.file]?.grew ?? .distantPast) < 20 }
        let reported = progresses.values.compactMap { progress -> DownloadList.Reported? in
            // Finder reports copying and unpacking the same way.
            guard progress.fileOperationKind == .downloading, !progress.isFinished, !progress.isCancelled, let url = progress.fileURL else { return nil }
            return .init(file: url.lastPathComponent, received: progress.completedUnitCount, total: progress.totalUnitCount)
        }
        let merged = DownloadList.merge(partials: live, reported: reported)
        for item in merged where firstSeen[item.name] == nil { firstSeen[item.name] = now }
        let names = Set(merged.map(\.name))
        firstSeen = firstSeen.filter { names.contains($0.key) }

        // A stalled one isn't complete, even if its final name is already there.
        let stillThere = Set(partials.compactMap { DownloadList.finalName($0.file) })
        for old in items where !names.contains(old.name) && finished.contains(old.name) && !stillThere.contains(old.name) {
            NotchAlertCoordinator.shared.show(
                NotchAlert(style: .symbol("checkmark.circle.fill"), title: "다운로드 완료",
                           detail: clippedForWing(old.name, limit: 18), tint: .green), duration: 4)
        }
        let sorted = merged.sorted { (firstSeen[$0.name] ?? now, $0.name) > (firstSeen[$1.name] ?? now, $1.name) }
        if sorted != items {
            withAnimation(SettingsMotion.resize) { items = sorted }
        }
        let busy = !merged.isEmpty || watched.values.contains { now.timeIntervalSince($0.found) < 10 }
        // Slowly for a paused one; not at all with nothing there.
        follow(every: busy ? 0.8 : partials.isEmpty ? nil : 5)
    }

    private func follow(every interval: TimeInterval?) {
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        timer = nil
        guard let interval else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { DownloadMonitor.shared.scan() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func openFolder() {
        if let folder = Self.folder { NSWorkspace.shared.open(folder) }
    }
}
