import CryptoKit
import Foundation
import Combine

/// Install status for one provider's hook config.
enum AgentHookInstallState: String {
    case updateAvailable
    case unmanaged
    case notInstalled
    case partial
    case installed
}

/// An explicit action affects one provider's registrations. Both use the same script.
@MainActor
final class AgentHookInstaller: ObservableObject {
    static let shared = AgentHookInstaller()

    @Published private(set) var claudeState: AgentHookInstallState = .notInstalled
    @Published private(set) var codexState: AgentHookInstallState = .notInstalled
    @Published private(set) var lastError: String?

    @Published private(set) var backups: [Backup] = []

    struct Backup: Identifiable {
        let provider: AgentProvider
        let url: URL
        let date: Date
        var id: URL { url }
    }

    func state(_ provider: AgentProvider) -> AgentHookInstallState {
        provider == .claude ? claudeState : codexState
    }

    enum InstallerError: LocalizedError {
        case unparseableConfig(String)
        case writeFailed(String)
        case unsafeFile(String)
        case modified
        case changed

        var errorDescription: String? {
            switch self {
            case .modified: return "직접 수정한 훅은 덮어쓰지 않아요. Dallang 데이터 폴더에서 기존 스크립트를 확인하세요."
            case .changed: return "파일이 변경됐어요. 설정 경로를 확인한 뒤 Dallang을 다시 시작하세요."
            case .unsafeFile(let name): return "\(name) 경로에 링크 또는 보호되지 않은 파일이 있어 변경하지 않았어요."
            case .unparseableConfig(let path):
                return "설정 파일의 \(path) 부분을 읽을 수 없어서 바꾸지 않았어요. 파일 내용을 확인해 주세요."
            case .writeFailed(let path):
                return "\(path) 파일을 저장하지 못했어요."
            }
        }
    }

    // MARK: - Paths

    /// Where the hook script is written. Contains the marker "dallang" in the
    /// path, which is what install/uninstall/status detection keys on.
    /// Deliberately a space-free path (NOT "Application Support") — hook commands
    /// run through `sh -c` and a space in an unquoted path breaks execution.
    nonisolated static var scriptURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".dallang", isDirectory: true)
            .appendingPathComponent(AgentHookScript.scriptFileName)
    }

    nonisolated static var claudeSettingsURL: URL {
        URL(fileURLWithPath: TranscriptFile.location(.claude).home, isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    nonisolated static var codexHooksURL: URL {
        URL(fileURLWithPath: TranscriptFile.location(.codex).home, isDirectory: true)
            .appendingPathComponent("hooks.json")
    }

    // MARK: - Event tables

    /// Claude Code events we register, with their matcher groups (nil = no matcher key).
    /// Notification matchers are the official attention signals (research-critic).
    private nonisolated static let claudeEvents: [(event: String, matchers: [String?])] = [
        ("SessionStart", [nil]),
        ("UserPromptSubmit", [nil]),
        ("PreToolUse", ["*"]),
        ("PostToolUse", ["*"]),
        ("PostToolUseFailure", ["*"]),
        ("PermissionRequest", ["*"]),
        ("PreCompact", ["auto", "manual"]),
        ("Stop", [nil]),
        ("SubagentStop", [nil]),
        ("SubagentStart", [nil]), ("StopFailure", [nil]),
        ("PostCompact", [nil]), ("PostToolBatch", [nil]),
        ("SessionEnd", [nil]),
        ("Notification", ["agent_needs_input|agent_completed|idle_prompt|permission_prompt|elicitation_dialog"]),
    ]

    /// Codex hook events (Codex ships ~10 events now; these are the ones we consume).
    /// Codex hooks are enabled by default — no config.toml feature flag is touched.
    private nonisolated static let codexEvents: [String] = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse", "Stop",
    ]

    // Quoted defensively even though the path is space-free.
    private nonisolated static var claudeCommand: String { "\"\(scriptURL.path)\" claude" }
    private nonisolated static var codexCommand: String { "\"\(scriptURL.path)\" codex" }

    // Check every destination before modifying the first one, including
    // dangling symlinks (which fileExists would report as absent).
    private nonisolated static func validate(_ url: URL) throws {
        var current = ""
        let components = url.pathComponents.dropFirst()
        for (index, component) in components.enumerated() {
            guard component != "..", component != "." else { throw InstallerError.unsafeFile(url.lastPathComponent) }
            current += "/" + component
            var info = stat()
            if lstat(current, &info) != 0 {
                if errno == ENOENT { return }
                throw InstallerError.unsafeFile(url.lastPathComponent)
            }
            if index == components.count - 1 {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == getuid()
                else { throw InstallerError.unsafeFile(url.lastPathComponent) }
            } else if info.st_mode & S_IFMT != S_IFDIR {
                throw InstallerError.unsafeFile(url.lastPathComponent)
            }
        }
    }

    // Only the configured home may be a link. Never follow a linked settings file.
    nonisolated static func destination(_ provider: AgentProvider, location: TranscriptFile.Location) throws -> URL {
        let base = location.directory
        guard base != "/" else { throw InstallerError.unsafeFile("home") }
        if let resolved = realpath(location.home, nil) {
            defer { free(resolved) }
            guard String(cString: resolved) == base else { throw InstallerError.changed }
        } else if errno != ENOENT || location.home != base {
            throw InstallerError.changed
        }
        let file = URL(fileURLWithPath: base, isDirectory: true)
            .appendingPathComponent(provider == .claude ? "settings.json" : "hooks.json")
        try validate(file)
        try validateDirectory(file.deletingLastPathComponent())
        return file
    }

    private nonisolated static func validateDirectory(_ dir: URL) throws {
        var st = stat()
        if lstat(dir.path, &st) != 0, errno == ENOENT { return }
        guard st.st_mode & S_IFMT == S_IFDIR, st.st_uid == getuid(), st.st_mode & 0o002 == 0
        else { throw InstallerError.unsafeFile(dir.lastPathComponent) }
    }

    private static func config(_ provider: AgentProvider) throws -> URL {
        try destination(provider, location: TranscriptFile.location(provider))
    }

    /// SHA-256 of scripts shipped by earlier versions, which may be replaced.
    private static let legacyHashes: Set<String> = [
        // The first public version, which needed the developer tools' python3.
        "d3b429377f429334e0951850db80c85a7834ebae90112e6575907c229a2d09f1",
    ]

    private static func known(_ data: Data) -> Bool {
        data == Data(AgentHookScript.text.utf8) ||
        legacyHashes.contains(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    // MARK: - Status (read only)

    func refreshStatus() {
        claudeState = Self.status(.claude)
        codexState = Self.status(.codex)
        backups = [AgentProvider.claude, .codex].flatMap { Self.history($0) }
    }

    private static func status(_ provider: AgentProvider) -> AgentHookInstallState {
        do {
            let url = try config(provider)
            try validate(scriptURL)
            let root = try json(try read(url))
            guard let hooks = root["hooks"] as? [String: Any] else { return .notInstalled }
            let events = provider == .claude ? claudeEvents.map(\.event) : codexEvents
            let command = provider == .claude ? claudeCommand : codexCommand
            let found = events.filter { contains(hooks[$0], command) }
            guard !found.isEmpty || contains(hooks["Interrupt"], command) else { return .notInstalled }
            guard let script = try read(scriptURL), known(script) else { return .partial }
            if script != Data(AgentHookScript.text.utf8) { return .updateAvailable }
            let attrs = try FileManager.default.attributesOfItem(atPath: scriptURL.path)
            return found.count == events.count && !contains(hooks["Interrupt"], command)
                && attrs[.posixPermissions] as? Int == 0o700 ? .installed : .partial
        } catch { return .unmanaged }
    }

    private static func contains(_ value: Any?, _ command: String) -> Bool {
        let groups = value as? [[String: Any]] ?? []
        return groups.contains { group in
            (group["hooks"] as? [[String: Any]])?.contains { $0["command"] as? String == command } == true
        }
    }

    // MARK: - User actions

    func install(_ provider: AgentProvider) { change(provider, installing: true) }
    func uninstall(_ provider: AgentProvider) { change(provider, installing: false) }

    private func change(_ provider: AgentProvider, installing: Bool) {
        lastError = nil
        defer { refreshStatus() }
        do {
            let url = try Self.config(provider)
            let original = try Self.read(url)
            let root = try Self.json(original)
            let before = root["hooks"] as? [String: Any] ?? [:]
            var hooks = before
            let command = provider == .claude ? Self.claudeCommand : Self.codexCommand
            for (event, value) in before {
                guard let groups = value as? [[String: Any]] else { throw InstallerError.unparseableConfig(event) }
                let kept = Self.removeOurHooks(from: groups, command: command)
                if Self.contains(value, command) { hooks[event] = kept.isEmpty ? nil : kept }
            }
            if installing {
                let events = provider == .claude ? Self.claudeEvents : Self.codexEvents.map { (event: $0, matchers: [nil] as [String?]) }
                for (event, matchers) in events {
                    var groups = hooks[event] as? [[String: Any]] ?? []
                    for matcher in matchers {
                        var item: [String: Any] = ["type": "command", "command": command]
                        if provider == .codex { item["timeout"] = 5 }
                        var group: [String: Any] = ["hooks": [item]]
                        if let matcher { group["matcher"] = matcher }
                        groups.append(group)
                    }
                    hooks[event] = groups
                }
            }
            let updated = try Self.replacingHooks(in: original, with: hooks, previous: before)
            if installing {
                let script = try Self.read(Self.scriptURL)
                if let script, !Self.known(script) { throw InstallerError.modified }
                let desired = Data(AgentHookScript.text.utf8)
                let attrs = try? FileManager.default.attributesOfItem(atPath: Self.scriptURL.path)
                if script != desired || attrs?[.posixPermissions] as? Int != 0o700 {
                    if let script, script != desired { try Self.archive(script, name: "script") }
                    try Self.writePrivate(desired, to: Self.scriptURL, mode: 0o700, expected: script)
                }
            }
            if let updated {
                try Self.replaceConfig(updated, at: url, provider: provider, original: original)
            }
            // An unreadable or manually managed config may still depend on this script.
            if !installing { try Self.removeUnusedScript() }
        } catch { lastError = error.localizedDescription }
    }

    private static func removeUnusedScript() throws {
        for provider in [AgentProvider.claude, .codex] {
            guard let file = try? config(provider), let root = try? json(read(file)) else { return }
            if let hooks = root["hooks"] as? [String: Any],
               hooks.values.contains(where: { contains($0, claudeCommand) || contains($0, codexCommand) }) { return }
        }
        guard let script = try read(scriptURL), known(script) else { return }
        try validate(scriptURL)
        try FileManager.default.removeItem(at: scriptURL)
    }

    /// Remove our command entries from each matcher group; drop groups left empty.
    /// All non-Dallang entries are preserved byte-for-byte (same parsed values).
    private nonisolated static func removeOurHooks(from groups: [[String: Any]], command: String) -> [[String: Any]] {
        var result: [[String: Any]] = []
        for var group in groups {
            if let inner = group["hooks"] as? [[String: Any]] {
                let kept = inner.filter { hook in
                    guard let cmd = hook["command"] as? String else { return true }
                    return cmd != command
                }
                if kept.isEmpty && inner.count != kept.count {
                    // Group existed only for our hooks — drop it entirely.
                    continue
                }
                group["hooks"] = kept
            }
            result.append(group)
        }
        return result
    }

    // MARK: - Protected backups

    nonisolated static var backupDirectory: URL {
        scriptURL.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
    }

    private static func history(_ provider: AgentProvider) -> [Backup] {
        snapshots(provider.rawValue).map { Backup(provider: provider, url: $0.url, date: $0.date) }
    }

    private static func snapshots(_ name: String) -> [(url: URL, date: Date)] {
        let dir = backupDirectory
        guard (try? validate(dir.appendingPathComponent("check"))) != nil,
              (try? validateDirectory(dir)) != nil,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])
        else { return [] }
        return files.compactMap { file -> (url: URL, date: Date)? in
            guard file.lastPathComponent.hasPrefix(name + "-"), file.pathExtension == "bak",
                  UUID(uuidString: String(file.deletingPathExtension().lastPathComponent.dropFirst(name.count + 1))) != nil,
                  (try? validate(file)) != nil,
                  let date = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate else { return nil }
            return (file, date)
        }.sorted { $0.date > $1.date }
    }

    /// Keeps the latest three copies of a file Dallang is about to change.
    static func archive(_ data: Data, name: String) throws {
        let dir = backupDirectory
        let file = dir.appendingPathComponent(name + "-" + UUID().uuidString + ".bak")
        try validate(file)
        try validateDirectory(dir)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(dir.path, O_DIRECTORY | O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw InstallerError.unsafeFile("backups") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), fchmod(fd, 0o700) == 0 else {
            throw InstallerError.unsafeFile("backups")
        }
        let previous = snapshots(name)
        if let latest = previous.first, try read(latest.url) == data { return }
        try writePrivate(data, to: file, mode: 0o600, expected: nil)
        // Only rotate files created by this backup scheme. Never touch legacy files.
        for old in previous.dropFirst(2) {
            try validate(old.url)
            guard unlinkat(fd, old.url.lastPathComponent, 0) == 0 || errno == ENOENT
            else { throw InstallerError.writeFailed("backups") }
        }
    }

    private static func replaceConfig(_ data: Data, at url: URL, provider: AgentProvider, original: Data?) throws {
        if let original { try archive(original, name: provider.rawValue) }
        guard try config(provider) == url else { throw InstallerError.changed }
        try writePrivate(data, to: url, mode: 0o600, expected: original)
    }

    func restore(_ backup: Backup) {
        defer { refreshStatus() }
        lastError = nil
        do {
            guard Self.history(backup.provider).contains(where: { $0.id == backup.id }),
                  let data = try Self.read(backup.url) else { throw InstallerError.changed }
            let root = try Self.json(data)
            let file = try Self.config(backup.provider)
            let current = try Self.read(file)
            guard data != current else { return }
            let command = backup.provider == .claude ? Self.claudeCommand : Self.codexCommand
            if let hooks = root["hooks"] as? [String: Any], hooks.values.contains(where: { Self.contains($0, command) }) {
                if let script = try Self.read(Self.scriptURL) {
                    guard Self.known(script) else { throw InstallerError.modified }
                } else {
                    try Self.writePrivate(Data(AgentHookScript.text.utf8), to: Self.scriptURL, mode: 0o700, expected: nil)
                }
            }
            try Self.replaceConfig(data, at: file, provider: backup.provider, original: current)
        } catch { lastError = error.localizedDescription }
    }

    // MARK: - Preserve bytes outside the top-level hooks value

    private static func json(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty else { return [:] }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["hooks"] == nil || object["hooks"] is [String: Any] else {
            throw InstallerError.unparseableConfig("hooks")
        }
        return object
    }

    private static func replacingHooks(in original: Data?, with hooks: [String: Any],
                                       previous: [String: Any]) throws -> Data? {
        guard !NSDictionary(dictionary: previous).isEqual(to: hooks) else { return nil }
        let source = original.flatMap { $0.isEmpty ? nil : $0 } ?? Data("{}\n".utf8)
        let bytes = Array(source)
        let invalid = InstallerError.unparseableConfig("hooks")
        guard String(data: source, encoding: .utf8) != nil else { throw invalid }
        var depth = 0, i = 0, close: Int?, valueStart: Int?, span: Range<Int>?
        // JSONSerialization already validated the document. Skip quoted strings,
        // including escaped quotes and keys such as "\u0068ooks".
        while i < bytes.count {
            let c = bytes[i]
            if c == 34 {
                let start = i
                i += 1
                while i < bytes.count && bytes[i] != 34 { i += bytes[i] == 92 ? 2 : 1 }
                guard i < bytes.count else { throw invalid }
                if depth == 1 {
                    var j = i + 1
                    while j < bytes.count && [9, 10, 13, 32].contains(bytes[j]) { j += 1 }
                    if j < bytes.count, bytes[j] == 58,
                       try JSONDecoder().decode(String.self, from: Data(bytes[start...i])) == "hooks" {
                        guard valueStart == nil else { throw invalid }
                        j += 1
                        while j < bytes.count && [9, 10, 13, 32].contains(bytes[j]) { j += 1 }
                        guard j < bytes.count, bytes[j] == 123 else { throw invalid }
                        valueStart = j
                    }
                }
            } else if c == 123 || c == 91 { depth += 1 }
            else if c == 125 || c == 93 {
                depth -= 1
                if depth == 1, let start = valueStart, span == nil { span = start..<(i + 1) }
                if depth == 0 { close = i }
            }
            i += 1
        }
        let encoded = try JSONSerialization.data(withJSONObject: hooks, options: [.sortedKeys, .withoutEscapingSlashes])
        var updated = source
        if let span {
            updated.replaceSubrange(span, with: encoded)
        } else {
            let root = try json(source)
            guard let close, root["hooks"] == nil else { throw invalid }
            let prefix = (root.isEmpty ? "" : ",") + (bytes.contains(10) ? "\n  " : "") + "\"hooks\": "
            updated.insert(contentsOf: Data(prefix.utf8) + encoded, at: close)
        }
        guard let result = try json(updated)["hooks"] as? [String: Any],
              NSDictionary(dictionary: result).isEqual(to: hooks) else { throw invalid }
        return updated
    }

    private nonisolated static func read(_ url: URL) throws -> Data? {
        try validate(url)
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw InstallerError.unsafeFile(url.lastPathComponent) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_nlink == 1, st.st_mode & S_IFMT == S_IFREG else {
            throw InstallerError.unsafeFile(url.lastPathComponent)
        }
        return try handle.readToEnd() ?? Data()
    }

    private nonisolated static func writePrivate(_ data: Data, to url: URL, mode: mode_t, expected: Data?) throws {
        try validate(url)
        let dir = url.deletingLastPathComponent()
        try validateDirectory(dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let dirFD = open(dir.path, O_DIRECTORY | O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard dirFD >= 0 else { throw InstallerError.unsafeFile(url.lastPathComponent) }
        defer { close(dirFD) }
        let tmp = ".dallang-" + UUID().uuidString
        let fd = openat(dirFD, tmp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode)
        guard fd >= 0 else { throw InstallerError.writeFailed(url.lastPathComponent) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { unlinkat(dirFD, tmp, 0) }
        try handle.write(contentsOf: data)
        guard fchmod(fd, mode) == 0, fsync(fd) == 0 else {
            throw InstallerError.writeFailed(url.lastPathComponent)
        }
        // fsync is required above. Request the stronger device flush where supported.
        _ = fcntl(fd, F_FULLFSYNC)
        try handle.close()
        guard try read(url) == expected else { throw InstallerError.changed }
        guard renameat(dirFD, tmp, dirFD, url.lastPathComponent) == 0 else {
            throw InstallerError.writeFailed(url.lastPathComponent)
        }
    }
}
