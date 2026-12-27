import Foundation
import AppKit
import Combine

/// Single source of truth for live agent sessions. Owns the socket server and
/// the per-session transcript tailers; applies the hook status → state machine;
/// discovers pre-existing sessions from transcripts on launch; polls Codex
/// liveness; and drives notifications.
@MainActor
final class AgentSessionStore: ObservableObject {
    static let shared = AgentSessionStore()

    @Published private(set) var sessions: [String: AgentSession] = [:]
    /// True while the socket server is bound and listening.
    @Published private(set) var socketActive = false
    @Published private(set) var transcriptWarnings = Set<AgentProvider>()

    /// Sessions sorted: needs-attention first, then most recent activity.
    var orderedSessions: [AgentSession] {
        sessions.values.sorted { a, b in
            if a.state.needsAttention != b.state.needsAttention {
                return a.state.needsAttention
            }
            return a.lastActivity > b.lastActivity
        }
    }

    /// Any session needing the user's attention (input or permission).
    var attention: Bool {
        sessions.values.contains { $0.state.needsAttention }
    }

    var liveSessionCount: Int {
        sessions.values.filter { $0.state != .ended }.count
    }

    private let server = AgentSocketServer()
    private var tailers: [String: AgentTranscriptTailer] = [:]
    private var livenessTimer: Timer?
    private var staleTimer: Timer?
    private var livenessMisses: [String: Int] = [:]
    private var removalTasks: [String: Task<Void, Never>] = [:]
    private var started = false

    /// Sessions linger this long after `ended` before disappearing.
    private let endedLinger: TimeInterval = 60

    // MARK: - Lifecycle

    /// Idempotent. Call once at app launch (AppDelegate).
    func start() {
        guard !started else { return }
        started = true

        server.onEnvelope = { [weak self] envelope in
            MainActor.assumeIsolated { self?.ingest(envelope) }
        }
        server.onTerminalCompletion = { id, status, seconds in
            MainActor.assumeIsolated {
                TerminalNotify.handle(id: id, status: status, seconds: seconds)
            }
        }
        socketActive = server.start()
        // Hook installation and upgrades require an explicit action in Settings.

        discoverExisting()

        startLivenessTimer()

        let stale = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sweepStaleSessions() }
        }
        stale.tolerance = 5
        staleTimer = stale
    }

    private func startLivenessTimer() {
        livenessTimer?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollLiveness() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        livenessTimer = timer
    }

    func stop() {
        guard started else { return }
        started = false
        server.stop()
        socketActive = false
        livenessTimer?.invalidate(); livenessTimer = nil
        staleTimer?.invalidate(); staleTimer = nil
        for (_, tailer) in tailers { tailer.stop() }
        tailers.removeAll()
        for (_, task) in removalTasks { task.cancel() }
        removalTasks.removeAll()
        livenessMisses.removeAll()
    }

    // MARK: - Envelope ingestion (hook → state machine)

    func ingest(_ envelope: AgentHookEnvelope) {
        let key = AgentSession.key(provider: envelope.provider, sessionId: envelope.sessionId)
        let isNew = sessions[key] == nil

        // Don't materialize sessions we only ever hear "ended" from.
        if isNew && envelope.status == "ended" { return }

        var session = sessions[key] ?? AgentSession(provider: envelope.provider, sessionId: envelope.sessionId)
        let previousState = session.state
        if previousState == .ended && !["SessionStart", "UserPromptSubmit"].contains(envelope.event) { return }
        let receivedAt = Date()
        guard session.activity.accept(envelope, now: receivedAt) else { return }
        if envelope.event == "UserPromptSubmit" && envelope.agentID == "main" {
            session.lastPromptAt = receivedAt
        }
        session.running = session.activity.execution(at: receivedAt).isBusy

        // Merge facts carried by every envelope.
        if let cwd = envelope.cwd, !cwd.isEmpty { session.cwd = cwd }
        if let path = envelope.transcriptPath, !path.isEmpty {
            if TranscriptFile.accepts(path, provider: session.provider) {
                session.transcriptPath = path
            } else {
                // An event is not authority to add a new trusted directory.
                transcriptWarnings.insert(session.provider)
            }
        }
        if let mode = envelope.permissionMode { session.permissionMode = mode }
        if let interactive = envelope.interactive { session.interactive = interactive }
        if let pid = envelope.processID, envelope.agentID == "main" {
            session.processID = pid
            let identity = Self.identity(pid)
            session.processStart = identity?.start
            session.processName = identity?.name
        }
        if let origin = envelope.codexOrigin { session.codexOrigin = origin }
        if let model = envelope.model, !model.isEmpty { session.model = model }
        if session.transcriptPath == nil, envelope.transcriptPath?.isEmpty != false,
           envelope.provider == .claude, !session.cwd.isEmpty {
            let fallback = Self.claudeFallbackTranscriptPath(cwd: session.cwd, sessionId: envelope.sessionId)
            if TranscriptFile.accepts(fallback, provider: .claude) { session.transcriptPath = fallback }
        }

        let completedHint = ["Stop", "SubagentStop", "Interrupt"].contains(envelope.event) || envelope.notificationType == "agent_completed"
        session.state = session.activity.state(at: Date())
        if envelope.event == "SessionEnd" {
            session.state = .ended
            session.endedAt = Date()
            stopTailer(for: key)
            scheduleRemoval(of: key)
        }
        if (completedHint || envelope.event == "StopFailure" || envelope.event == "SessionEnd") && !session.running {
            AgentUsageManager.shared.finished(envelope.provider)
        }

        session.lastActivity = Date()
        session.isStale = false
        session.revision &+= 1
        if session.state != .ended {
            removalTasks.removeValue(forKey: key)?.cancel()
            session.endedAt = nil
        }
        sessions[key] = session

        ensureTailer(for: session)

        AgentNotifier.shared.sessionTransition(
            from: previousState, session: session, completedHint: completedHint)
    }

    // MARK: - Transcript tailers

    private func ensureTailer(for session: AgentSession) {
        let key = session.id
        guard session.state != .ended,
              let path = session.transcriptPath, TranscriptFile.accepts(path, provider: session.provider),
              tailers[key]?.path != path
        else { return }
        stopTailer(for: key)
        let provider = session.provider
        let tailer = AgentTranscriptTailer(provider: provider, path: path) { [weak self] events, isHistorical in
            MainActor.assumeIsolated {
                self?.applyTranscriptEvents(events, to: key, historical: isHistorical)
            }
        }
        tailer.onAttached = { [weak self, weak tailer] in
            MainActor.assumeIsolated {
                guard let self, let tailer, self.tailers[key] === tailer else { return }
                self.transcriptWarnings.remove(provider)
            }
        }
        tailer.onReadFailure = { [weak self, weak tailer] in
            MainActor.assumeIsolated {
                guard let self, let tailer, self.tailers[key] === tailer else { return }
                self.transcriptWarnings.insert(provider)
                self.stopTailer(for: key)
            }
        }
        tailers[key] = tailer
        tailer.start()
    }

    private func stopTailer(for key: String) {
        tailers.removeValue(forKey: key)?.stop()
    }

    private func applyTranscriptEvents(_ events: [AgentTranscriptEvent], to key: String,
                                       historical: Bool = false) {
        guard var session = sessions[key] else { return }
        var changed = false
        for event in events {
            switch event {
            case .assistantMessage, .userPrompt: break
            case .usage(let tokens, let window):
                session.tokensUsed = tokens
                if let window { session.contextWindow = window }
                changed = true
            case .model(let model):
                if session.model != model { session.model = model; changed = true }
            case .interrupted(let timestamp):
                if let timestamp, let prompt = session.lastPromptAt, timestamp < prompt { continue }
                // Stale interrupts from the initial catch-up parse must not
                // flip a session the hooks just told us is busy.
                guard !historical else { break }
                if session.running || session.state.isBusy || session.state == .permissionRequest || session.activity.stalled {
                    session.state = .idle
                    session.activity.interrupt()
                    session.running = false
                    AgentUsageManager.shared.finished(session.provider)
                    changed = true
                }
            case .toolStarted(let toolEvent):
                session.appendToolEvent(toolEvent)
                changed = true
            case .toolFinished(let id, let success):
                session.finishToolEvent(id: id, success: success)
                changed = true
            }
        }
        guard changed else { return }
        if !historical {
            session.lastActivity = Date()
            session.isStale = false
        }
        session.revision &+= 1
        sessions[key] = session
    }

    // MARK: - Discovery of pre-existing sessions

    /// Scan recent Claude / Codex transcripts so sessions started before
    /// Dallang launched still show up (state is a best guess, no PID).
    func discoverExisting() {
        let cutoffMinutes = SettingsStore.shared.agentsIdleCutoffMinutes
        let existingKeys = Set(sessions.keys)
        Task.detached(priority: .utility) {
            let discovered = AgentSessionDiscovery.discover(
                cutoff: Date().addingTimeInterval(-cutoffMinutes * 60))
            await MainActor.run {
                let store = AgentSessionStore.shared
                for var session in discovered {
                    let key = session.id
                    // Hook-fed sessions always win over discovery.
                    guard !existingKeys.contains(key), store.sessions[key] == nil else { continue }
                    session.revision = 1
                    store.sessions[key] = session
                    store.ensureTailer(for: session)
                }
            }
        }
    }

    // MARK: - Codex liveness

    private static func identity(_ pid: pid_t) -> (start: UInt64, name: String)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let name = withUnsafeBytes(of: &info.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return (info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec, name)
    }

    @Published private(set) var desktopBusy = false
    private var scanningDesktop = false
    private var lastDesktopCheck = ProcessInfo.processInfo.systemUptime - 5
    private var desktopPID: pid_t?
    private var desktopMisses = 0
    private var desktopStart: Date?

    private func checkDesktop() {
        guard !scanningDesktop else { return }
        guard UserDefaults.standard.bool(forKey: ClaudeDesktopActivity.key),
              let app = Self.runningClaudeDesktop() else {
            if desktopBusy { desktopBusy = false; AgentUsageManager.shared.finished(.claude) }
            desktopPID = nil
            desktopMisses = 0
            desktopStart = nil
            return
        }
        let pid = app.processIdentifier
        if desktopPID != pid {
            desktopPID = pid
            desktopBusy = false
            desktopMisses = 0
            desktopStart = nil
        }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard uptime - lastDesktopCheck >= 5 else { return }
        lastDesktopCheck = uptime
        scanningDesktop = true
        Task {
            defer { scanningDesktop = false }
            let found = await Task.detached(priority: .utility) {
                ClaudeDesktopActivity.generating(pid: pid)
            }.value
            guard started, !app.isTerminated, desktopPID == pid,
                  UserDefaults.standard.bool(forKey: ClaudeDesktopActivity.key) else { return }
            desktopMisses = found ? 0 : min(2, desktopMisses + 1)
            if found && desktopStart == nil { desktopStart = Date() }
            if desktopMisses >= 2 { desktopStart = nil }
            let busy = desktopStart.map { -$0.timeIntervalSinceNow < 10800 } ?? false
            if busy != desktopBusy {
                desktopBusy = busy
                if !busy { AgentUsageManager.shared.finished(.claude) }
            }
        }
    }

    private static func runningClaudeDesktop() -> NSRunningApplication? {
        for bundleID in ["com.anthropic.claudefordesktop", "com.anthropic.claude"] {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first(where: { !$0.isTerminated }) {
                return app
            }
        }
        return nil
    }

    func isWorking(_ provider: AgentProvider) -> Bool {
        (provider == .claude && desktopBusy) || sessions.values.contains {
            $0.provider == provider && $0.running && !$0.isStale
        }
    }

    func needsApproval(_ provider: AgentProvider) -> Bool {
        sessions.values.contains { $0.provider == provider && !$0.isStale && $0.activity.needsApproval(at: Date()) }
    }

    func needsReview(_ provider: AgentProvider) -> Bool {
        sessions.values.contains {
            $0.provider == provider && !$0.isStale && ($0.activity.needsApproval(at: Date()) || $0.activity.stalled)
        }
    }

    private func pollLiveness(at now: Date = Date()) {
        checkDesktop()
        for (key, var session) in sessions {
            if session.running || session.state == .permissionRequest {
                let original = session.activity
                session.activity.expirePermissions(at: now)
                if let pid = session.processID {
                    session.activity.checkTools(at: now) { AgentProcessProbe.hasShell(pid) }
                }
                let next = session.activity.state(at: now)
                let active = session.activity.execution(at: now).isBusy
                if session.activity != original || next != session.state || session.running != active {
                    let previous = session.state
                    let finished = (session.running && !active) || (previous == .permissionRequest && next == .idle)
                    session.running = active
                    session.state = next
                    session.isStale = !active && !next.needsAttention
                    session.revision &+= 1
                    sessions[key] = session
                    if finished { AgentUsageManager.shared.finished(session.provider) }
                    AgentNotifier.shared.sessionTransition(from: previous, session: session)
                }
            }
            guard session.state != .ended,
                  let pid = session.processID
            else { continue }
            var alive = kill(pid, 0) == 0 || errno == EPERM
            if let start = session.processStart, let actual = Self.identity(pid),
               actual.start != start || actual.name != session.processName { alive = false }
            if alive {
                livenessMisses[key] = nil
            } else {
                let misses = (livenessMisses[key] ?? 0) + 1
                livenessMisses[key] = misses
                if misses >= 2 {
                    livenessMisses.removeValue(forKey: key)
                    var ended = session
                    if ended.running { AgentUsageManager.shared.finished(ended.provider) }
                    ended.state = .ended
                    ended.running = false
                    ended.endedAt = Date()
                    ended.activity = AgentActivityEvaluator()
                    ended.revision &+= 1
                    sessions[key] = ended
                    stopTailer(for: key)
                    scheduleRemoval(of: key)
                }
            }
        }
    }

    // MARK: - Stale sweep & removal

    private func sweepStaleSessions() {
        let cutoff = SettingsStore.shared.agentsIdleCutoffMinutes * 60
        guard cutoff > 0 else { return }
        let now = Date()
        for (key, session) in sessions {
            guard session.state != .ended else { continue }
            if session.activity.execution(at: now).isBusy || session.activity.needsApproval(at: now) { continue }
            let idle = now.timeIntervalSince(session.lastActivity)
            if idle > cutoff * 2 {
                // Long-dead: drop silently.
                stopTailer(for: key)
                livenessMisses[key] = nil
                removalTasks.removeValue(forKey: key)?.cancel()
                sessions.removeValue(forKey: key)
            } else if idle > cutoff, !session.isStale {
                var stale = session
                stale.isStale = true
                if stale.state.isBusy { stale.state = .idle }
                stale.revision &+= 1
                sessions[key] = stale
            }
        }
    }

    private func scheduleRemoval(of key: String) {
        removalTasks[key]?.cancel()
        removalTasks[key] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(60 * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            if self.sessions[key]?.state == .ended {
                self.livenessMisses[key] = nil
                self.sessions.removeValue(forKey: key)
            }
            self.removalTasks.removeValue(forKey: key)
        }
    }

    // MARK: - Helpers

    /// Codex ids are wrapped (`codex:<call_id>`) so the hook channel and the
    /// rollout-transcript channel dedupe onto one feed entry.
    nonisolated static func toolEventId(_ toolUseId: String, provider: AgentProvider) -> String {
        provider == .codex ? AgentTranscriptParser.codexEventId(toolUseId) : toolUseId
    }

    /// `~/.claude/projects/<sanitized cwd>/<session_id>.jsonl`.
    /// Claude Code keeps ASCII letters/digits and maps every other character
    /// (including '_' and non-ASCII) to '-', without collapsing runs.
    nonisolated static func claudeFallbackTranscriptPath(cwd: String, sessionId: String) -> String {
        let projectDir = String(cwd.map { c -> Character in
            (c.isASCII && (c.isLetter || c.isNumber)) ? c : "-"
        })
        return "\(TranscriptFile.root(.claude))/\(projectDir)/\(sessionId).jsonl"
    }
}

// MARK: - Discovery (off-main worker)

/// Scans on-disk transcripts for recently-active sessions. Pure functions,
/// runs on a background task.
enum AgentSessionDiscovery {

    static func discover(cutoff: Date) -> [AgentSession] {
        var result: [AgentSession] = []
        result.append(contentsOf: discoverClaude(cutoff: cutoff))
        result.append(contentsOf: discoverCodex(cutoff: cutoff))
        return result
    }

    // MARK: Claude — ~/.claude/projects/*/*.jsonl

    private static func discoverClaude(cutoff: Date) -> [AgentSession] {
        let projectsDir = TranscriptFile.root(.claude)
        let fm = FileManager.default
        guard (try? fm.attributesOfItem(atPath: projectsDir)[.type]) as? FileAttributeType == .typeDirectory,
              let projects = try? fm.contentsOfDirectory(atPath: projectsDir) else { return [] }

        var sessions: [AgentSession] = []
        for project in projects {
            let dir = projectsDir + "/" + project
            guard (try? fm.attributesOfItem(atPath: dir)[.type]) as? FileAttributeType == .typeDirectory,
                  let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for file in files where file.hasSuffix(".jsonl") {
                let path = dir + "/" + file
                guard let mtime = fileModificationDate(path), mtime > cutoff else { continue }
                let sessionId = String(file.dropLast(".jsonl".count))
                guard !sessionId.isEmpty else { continue }
                if let session = buildClaudeSession(sessionId: sessionId, path: path, mtime: mtime) {
                    sessions.append(session)
                }
            }
        }
        return sessions
    }

    private static func buildClaudeSession(sessionId: String, path: String, mtime: Date) -> AgentSession? {
        let lines = tailLines(path: path, provider: .claude, maxLines: 50)
        guard !lines.isEmpty else { return nil }

        var session = AgentSession(provider: .claude, sessionId: sessionId)
        session.transcriptPath = path
        session.lastActivity = mtime
        session.interactive = nil

        let parser = AgentTranscriptParser(provider: .claude)
        var lastType: String?
        for line in lines {
            if let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
                if let cwd = obj["cwd"] as? String, !cwd.isEmpty { session.cwd = cwd }
                if let type = obj["type"] as? String, type == "assistant" || type == "user" {
                    if obj["isMeta"] as? Bool != true { lastType = type }
                }
            }
            for event in parser.parse(line: line) {
                apply(event, to: &session)
            }
        }
        guard !session.cwd.isEmpty else { return nil }

        // State guess: an assistant turn at the tail of a recently-touched file
        // usually means "finished, waiting for the user".
        if lastType == "assistant", Date().timeIntervalSince(mtime) < 600 {
            session.state = .waitingForInput
        } else {
            session.state = .idle
        }
        return session
    }

    // MARK: Codex — ~/.codex/sessions/**/*.jsonl (rollout files)

    private static func discoverCodex(cutoff: Date) -> [AgentSession] {
        let base = TranscriptFile.root(.codex)
        let fm = FileManager.default
        guard (try? fm.attributesOfItem(atPath: base)[.type]) as? FileAttributeType == .typeDirectory,
              let enumerator = fm.enumerator(atPath: base) else { return [] }

        var sessions: [AgentSession] = []
        while let rel = enumerator.nextObject() as? String {
            guard rel.hasSuffix(".jsonl") else { continue }
            let path = base + "/" + rel
            guard let mtime = fileModificationDate(path), mtime > cutoff else { continue }
            let fileName = (rel as NSString).lastPathComponent
            guard let sessionId = codexSessionId(fromRolloutFileName: fileName) else { continue }
            if let session = buildCodexSession(sessionId: sessionId, path: path, mtime: mtime) {
                sessions.append(session)
            }
        }
        return sessions
    }

    private static func buildCodexSession(sessionId: String, path: String, mtime: Date) -> AgentSession? {
        var session = AgentSession(provider: .codex, sessionId: sessionId)
        session.transcriptPath = path
        session.lastActivity = mtime
        session.interactive = nil

        // Head: session_meta / turn_context carry cwd + model.
        for line in headLines(path: path, maxLines: 8) {
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            let payload = (obj["payload"] as? [String: Any]) ?? obj
            if let cwd = payload["cwd"] as? String, !cwd.isEmpty { session.cwd = cwd }
            if let model = payload["model"] as? String, !model.isEmpty { session.model = model }
        }

        let parser = AgentTranscriptParser(provider: .codex)
        var lastWasAssistant = false
        for line in tailLines(path: path, provider: .codex, maxLines: 50) {
            if let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
                let payload = (obj["payload"] as? [String: Any]) ?? obj
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty { session.cwd = cwd }
            }
            let events = parser.parse(line: line)
            for event in events {
                apply(event, to: &session)
                if case .assistantMessage = event { lastWasAssistant = true }
                if case .userPrompt = event { lastWasAssistant = false }
                if case .toolStarted = event { lastWasAssistant = false }
            }
        }
        guard !session.cwd.isEmpty else { return nil }

        if lastWasAssistant, Date().timeIntervalSince(mtime) < 600 {
            session.state = .waitingForInput
        } else {
            session.state = .idle
        }
        return session
    }

    /// rollout-2025-07-18T10-42-58-<uuid>.jsonl → uuid (last 5 dash components).
    static func codexSessionId(fromRolloutFileName fileName: String) -> String? {
        let stem = fileName.hasSuffix(".jsonl") ? String(fileName.dropLast(".jsonl".count)) : fileName
        let parts = stem.split(separator: "-")
        guard parts.count >= 5 else { return nil }
        let uuid = parts.suffix(5).joined(separator: "-")
        return UUID(uuidString: uuid) != nil ? uuid : nil
    }

    // MARK: shared helpers

    private static func apply(_ event: AgentTranscriptEvent, to session: inout AgentSession) {
        switch event {
        case .assistantMessage: break
        case .usage(let tokens, let window):
            session.tokensUsed = tokens
            if let window { session.contextWindow = window }
        case .model(let model): session.model = model
        case .interrupted: session.state = .idle
        case .toolStarted(let toolEvent): session.appendToolEvent(toolEvent)
        case .toolFinished(let id, let success): session.finishToolEvent(id: id, success: success)
        case .userPrompt: break
        }
    }

    private static func fileModificationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    /// Last `maxLines` newline-separated chunks of a file, reading at most 256 KB.
    private static func tailLines(path: String, provider: AgentProvider, maxLines: Int) -> [Data] {
        guard let handle = TranscriptFile.reader(path, provider: provider) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let window: UInt64 = 256 * 1024
        let start = size > window ? size - window : 0
        do { try handle.seek(toOffset: start) } catch { return [] }
        guard let data = try? handle.read(upToCount: Int(window)), !data.isEmpty else { return [] }
        let newline: UInt8 = 0x0A
        var lines: [Data] = data.split(separator: newline, omittingEmptySubsequences: true)
        if start > 0, !lines.isEmpty {
            lines.removeFirst() // first chunk is probably a partial line
        }
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        return lines
    }

    private static func headLines(path: String, maxLines: Int) -> [Data] {
        guard let handle = TranscriptFile.reader(path, provider: .codex) else { return [] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024), !data.isEmpty else { return [] }
        let newline: UInt8 = 0x0A
        let lines: [Data] = data.split(separator: newline, omittingEmptySubsequences: true)
        return Array(lines.prefix(maxLines))
    }
}
