import Foundation

// MARK: - Transcript events

/// Facts extracted from a transcript, provider-agnostic.
enum AgentTranscriptEvent {
    case assistantMessage
    case usage(tokensUsed: Int, contextWindow: Int?)
    case model(String)
    case interrupted(Date?)
    case toolStarted(AgentToolEvent)
    case toolFinished(id: String, success: Bool)
    case userPrompt
}

// MARK: - Parser

/// Stateful line parser for Claude JSONL and Codex rollout transcripts.
/// Keeps a dedupe set for Codex call_ids so offset resets don't duplicate events.
final class AgentTranscriptParser {
    let provider: AgentProvider
    private var seenCallIds: Set<String> = []

    private func remember(_ id: String) -> Bool {
        guard id.utf8.count <= 512, !seenCallIds.contains(id) else { return false }
        if seenCallIds.count >= 4096 { seenCallIds.removeAll(keepingCapacity: true) }
        return seenCallIds.insert(id).inserted
    }

    init(provider: AgentProvider) {
        self.provider = provider
    }

    func parse(line: Data) -> [AgentTranscriptEvent] {
        guard !line.isEmpty else { return [] }
        switch provider {
        case .claude: return parseClaudeLine(line)
        case .codex: return parseCodexLine(line)
        }
    }

    // MARK: Claude JSONL

    private func parseClaudeLine(_ data: Data) -> [AgentTranscriptEvent] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = obj["type"] as? String
        else { return [] }

        var events: [AgentTranscriptEvent] = []
        switch type {
        case "assistant":
            if obj["isMeta"] as? Bool == true { return [] }
            guard let message = obj["message"] as? [String: Any] else { return [] }
            let model = message["model"] as? String
            if model == "<synthetic>" { return [] }
            if let model, !model.isEmpty { events.append(.model(model)) }

            if Self.hasText(message["content"]) { events.append(.assistantMessage) }
            if let usage = message["usage"] as? [String: Any] {
                let input = Self.intValue(usage["input_tokens"])
                let cacheCreate = Self.intValue(usage["cache_creation_input_tokens"])
                let cacheRead = Self.intValue(usage["cache_read_input_tokens"])
                let output = Self.intValue(usage["output_tokens"])
                let total = [input, cacheCreate, cacheRead, output].reduce(0) { $0 + min(max(0, $1), Int.max / 4) }
                if total > 0 {
                    events.append(.usage(tokensUsed: total, contextWindow: nil))
                }
            }

        case "user":
            // Tool results echoed back as user messages are not real prompts.
            if obj["toolUseResult"] != nil { return [] }
            if obj["isMeta"] as? Bool == true { return [] }
            // Esc-interrupt detection: produces no hook event, only this line.
            if let message = obj["message"] as? [String: Any] {
                let content = message["content"]
                let blocks = content as? [[String: Any]]
                let marker = content as? String ?? (blocks?.count == 1 ? blocks?.first?["text"] as? String : nil)
                if let marker, ["[Request interrupted by user]", "[Request interrupted by user for tool use]"].contains(marker.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    return [.interrupted(Self.timestamp(obj["timestamp"]))]
                }
                if Self.hasText(content) { events.append(.userPrompt) }
            }
        default:
            break
        }
        return events
    }

    private static func timestamp(_ value: Any?) -> Date? {
        guard let raw = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
    }

    private static func hasText(_ content: Any?) -> Bool {
        if let text = content as? String { return !text.isEmpty }
        return (content as? [[String: Any]])?.contains { ($0["text"] as? String)?.isEmpty == false } == true
    }

    // MARK: Codex rollout JSONL

    private func parseCodexLine(_ data: Data) -> [AgentTranscriptEvent] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = obj["type"] as? String
        else { return [] }
        let payload = (obj["payload"] as? [String: Any]) ?? obj

        switch type {
        case "response_item":
            return parseCodexResponseItem(payload)
        case "event_msg":
            return parseCodexEventMsg(payload, timestamp: obj["timestamp"] ?? payload["timestamp"])
        case "turn_context", "session_meta":
            var events: [AgentTranscriptEvent] = []
            if let model = payload["model"] as? String, !model.isEmpty {
                events.append(.model(model))
            }
            return events
        default:
            return []
        }
    }

    private func parseCodexResponseItem(_ payload: [String: Any]) -> [AgentTranscriptEvent] {
        guard let itemType = payload["type"] as? String else { return [] }
        switch itemType {
        case "message":
            guard (payload["role"] as? String) == "assistant" else { return [] }
            return Self.hasText(payload["content"]) ? [.assistantMessage] : []
        case "function_call":
            guard let callId = (payload["call_id"] as? String) ?? (payload["id"] as? String) else { return [] }
            guard remember(callId) else { return [] }
            let rawName = (payload["name"] as? String) ?? "tool"
            let isShell = ["exec_command", "shell", "shell_command", "local_shell", "container.exec"].contains(rawName)
            let name = isShell ? "Bash" : rawName
            let event = AgentToolEvent(id: Self.codexEventId(callId), name: name,
                                       status: .running, timestamp: Date())
            return [.toolStarted(event)]

        case "local_shell_call":
            guard let callId = (payload["call_id"] as? String) ?? (payload["id"] as? String) else { return [] }
            guard remember(callId) else { return [] }
            let event = AgentToolEvent(id: Self.codexEventId(callId), name: "Bash",
                                       status: .running, timestamp: Date())
            return [.toolStarted(event)]

        case "function_call_output":
            guard let callId = payload["call_id"] as? String else { return [] }
            let output = (payload["output"] as? String) ?? ""
            return [.toolFinished(id: Self.codexEventId(callId), success: Self.codexOutputSucceeded(output))]

        default:
            return []
        }
    }

    private func parseCodexEventMsg(_ payload: [String: Any], timestamp: Any?) -> [AgentTranscriptEvent] {
        guard let msgType = payload["type"] as? String else { return [] }
        switch msgType {
        case "turn_aborted":
            return [.interrupted(Self.timestamp(timestamp))]
        case "task_complete":
            // A turn that ends on an error (usage limit, API failure) fires no
            // Stop hook — only this record carries an `error`. Normal
            // completions stay with the Stop hook.
            if let error = payload["error"], !(error is NSNull) {
                return [.interrupted(Self.timestamp(timestamp))]
            }
            return []
        case "token_count":
            let info = (payload["info"] as? [String: Any]) ?? payload
            var used: Int?
            if let totalUsage = info["total_token_usage"] as? [String: Any] {
                let total = Self.intValue(totalUsage["total_tokens"])
                if total > 0 { used = total }
            }
            if used == nil {
                let flat = Self.intValue(info["total_tokens"])
                if flat > 0 { used = flat }
            }
            var window: Int?
            let w = Self.intValue(info["model_context_window"])
            if w > 0 { window = w }
            if let used {
                return [.usage(tokensUsed: used, contextWindow: window)]
            }
            return []
        case "agent_message":
            if let text = payload["message"] as? String,
               !text.trimmingCharacters(in: .whitespaces).isEmpty {
                return [.assistantMessage]
            }
            return []
        case "user_message":
            if let text = payload["message"] as? String,
               !text.trimmingCharacters(in: .whitespaces).isEmpty {
                return [.userPrompt]
            }
            return []
        default:
            return []
        }
    }

    /// Stable synthetic tool-event id for a Codex call_id.
    static func codexEventId(_ callId: String) -> String { "codex:\(callId)" }

    private static func codexOutputSucceeded(_ output: String) -> Bool {
        // The output string itself may be JSON {"output": "...", "metadata": {"exit_code": N}}.
        if let data = output.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let metadata = obj["metadata"] as? [String: Any] {
                let code = intValue(metadata["exit_code"])
                return code == 0
            }
            if let inner = obj["output"] as? String {
                return exitCodeFromText(inner) ?? true
            }
        }
        return exitCodeFromText(output) ?? true
    }

    private static func exitCodeFromText(_ text: String) -> Bool? {
        // Current Codex format: "Exit code: N" (anchored at output start);
        // legacy format: "... exited with code N".
        for pattern in [#"^Exit code: (\d+)"#, #"exited with code (\d+)"#] {
            if let range = text.range(of: pattern, options: .regularExpression) {
                let digits = text[range].drop { !$0.isNumber }
                return Int(digits) == 0
            }
        }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(exactly: d) ?? 0 }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) ?? 0 }
        return 0
    }
}

// All transcript readers, including startup discovery, use the same policy.
enum TranscriptFile {
    /// Only a locally configured home is allowed to resolve through a symlink.
    /// Hook-provided paths can name either spelling but cannot choose a root.
    struct Location {
        let home: String
        let logical: String
        let physical: String
        let directory: String

        init(_ provider: AgentProvider, homeDirectory: String = NSHomeDirectory(),
             environment: [String: String] = ProcessInfo.processInfo.environment) {
            let fallback = homeDirectory + (provider == .claude ? "/.claude" : "/.codex")
            let key = provider == .claude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME"
            let folder = provider == .claude ? "/projects" : "/sessions"
            let configured = environment[key] ?? fallback
            let expanded = configured.hasPrefix("~/") ? homeDirectory + String(configured.dropFirst()) : configured
            let base = expanded.hasPrefix("/") && expanded != "/" ? expanded : fallback
            home = base.hasSuffix("/") ? String(base.dropLast()) : base
            logical = home + folder
            // Resolve once, before accepting events. A later change to the
            // symlink must not redirect an already running app.
            if let resolved = realpath(home, nil) {
                directory = String(cString: resolved)
                free(resolved)
            } else {
                directory = home
            }
            physical = directory + folder
        }

        func relativePath(_ path: String) -> String? {
            guard path.utf8.count < Int(PATH_MAX), !path.utf8.contains(0),
                  path.hasSuffix(".jsonl") else { return nil }
            for prefix in [logical, physical] where path.utf8.starts(with: (prefix + "/").utf8) {
                let suffix = path.utf8.dropFirst(prefix.utf8.count + 1)
                guard !suffix.split(separator: 47, omittingEmptySubsequences: false).contains(where: {
                    $0.isEmpty || $0.elementsEqual("..".utf8) || $0.elementsEqual(".".utf8)
                }) else { return nil }
                return String(decoding: suffix, as: UTF8.self)
            }
            return nil
        }

        func reader(_ path: String) -> FileHandle? {
            guard let relative = relativePath(path), directory != "/" else { errno = EINVAL; return nil }
            let flags = O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY
            let base = open(directory, flags | O_DIRECTORY)
            guard base >= 0 else { return nil }
            var info = stat()
            guard fstat(base, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o002 == 0 else {
                close(base)
                errno = EACCES
                return nil
            }
            // Disallow all links from projects/ or sessions/ down. Preserve
            // ENOENT for the tailer's delayed-file retry.
            let child = (physical as NSString).lastPathComponent + "/" + relative
            let fd = openat(base, child, flags)
            let error = errno
            close(base)
            guard fd >= 0 else { errno = error; return nil }
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == getuid(), info.st_nlink == 1 else {
                close(fd)
                errno = EINVAL
                return nil
            }
            return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        }
    }

    private static let claude = Location(.claude)
    private static let codex = Location(.codex)

    static func location(_ provider: AgentProvider) -> Location {
        provider == .claude ? claude : codex
    }

    static func root(_ provider: AgentProvider) -> String { location(provider).physical }

    static func accepts(_ path: String, provider: AgentProvider) -> Bool {
        location(provider).relativePath(path) != nil
    }

    static func reader(_ path: String, provider: AgentProvider) -> FileHandle? {
        location(provider).reader(path)
    }
}

// A very long JSONL record (e.g. a pasted image) is discarded through its
// newline, so even a valid-looking suffix cannot turn into a second event.
struct TranscriptLines {
    static let limit = 1024 * 1024
    private var partial = Data()
    var discarding: Bool

    init(discarding: Bool = false) { self.discarding = discarding }

    mutating func append(_ chunk: Data, onLine: (Data) -> Void) {
        var start = chunk.startIndex
        while start < chunk.endIndex {
            let end = chunk[start...].firstIndex(of: 10) ?? chunk.endIndex
            if !discarding {
                if end - start <= Self.limit - partial.count {
                    partial.append(chunk[start..<end])
                } else {
                    discarding = true
                    partial.removeAll()
                }
            }
            guard end < chunk.endIndex else { break }
            if !discarding && !partial.isEmpty { onLine(partial) }
            discarding = false
            partial.removeAll(keepingCapacity: true)
            start = end + 1
        }
    }
}

// MARK: - Tailer

/// Watches one transcript file with a DispatchSource ([.write, .extend]),
/// debounces 100 ms, and incrementally parses new lines from a stored byte
/// offset (resetting if the file shrank). Events are delivered on the main queue.
final class AgentTranscriptTailer {

    let provider: AgentProvider
    let path: String

    /// Called on the main queue with each batch of parsed events, in file order.
    /// `isHistorical` is true for the initial catch-up parse of pre-existing
    /// content — consumers should ignore state-flipping events (interrupts) then.
    private let onEvents: (_ events: [AgentTranscriptEvent], _ isHistorical: Bool) -> Void

    var onAttached: (() -> Void)?
    var onReadFailure: (() -> Void)?

    private let queue = DispatchQueue(label: "dallang.agents.tailer", qos: .utility)
    private let parser: AgentTranscriptParser

    private var reader: FileHandle?
    private var source: DispatchSourceFileSystemObject?
    private var retryTimer: DispatchSourceTimer?
    private var debounceWork: DispatchWorkItem?

    private var offset: UInt64 = 0
    private var lines = TranscriptLines()
    private var stopped = false
    private var historicalEnd: UInt64 = 0

    /// How much history to parse when first attaching (keeps huge files cheap).
    private let initialTailBytes: UInt64 = 256 * 1024

    init(provider: AgentProvider, path: String,
         onEvents: @escaping (_ events: [AgentTranscriptEvent], _ isHistorical: Bool) -> Void) {
        self.provider = provider
        self.path = path
        self.onEvents = onEvents
        self.parser = AgentTranscriptParser(provider: provider)
    }

    deinit {
        let src = source
        let timer = retryTimer
        queue.async {
            // fd ownership belongs to the source's cancel handler; closing it
            // here as well would double-close a possibly-recycled descriptor.
            src?.cancel()
            timer?.cancel()
        }
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.attachOrRetry()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopped = true
            self.debounceWork?.cancel()
            self.retryTimer?.cancel()
            self.retryTimer = nil
            self.source?.cancel()
            self.source = nil
            self.reader = nil
        }
    }

    // MARK: Attach

    private func attachOrRetry() {
        guard source == nil, !stopped else { return }
        guard let handle = TranscriptFile.reader(path, provider: provider) else {
            guard errno == ENOENT else {
                retryTimer?.cancel()
                retryTimer = nil
                if let report = onReadFailure { DispatchQueue.main.async { report() } }
                return
            }
            // Transcript may not exist yet (hook fired before the first write) —
            // poll every 2s until it appears.
            if retryTimer == nil {
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + 2, repeating: 2)
                timer.setEventHandler { [weak self] in self?.attachOrRetry() }
                timer.resume()
                retryTimer = timer
            }
            return
        }
        retryTimer?.cancel()
        retryTimer = nil
        reader = handle
        if let report = onAttached { DispatchQueue.main.async { report() } }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: handle.fileDescriptor, eventMask: [.write, .extend, .delete, .rename], queue: queue)
        src.setEventHandler { [weak self] in
            guard let self, let source = self.source else { return }
            if !source.data.intersection([.delete, .rename]).isEmpty {
                source.cancel()
                self.source = nil
                self.reader = nil
                self.attachOrRetry()
            } else {
                self.scheduleParse()
            }
        }
        src.setCancelHandler { try? handle.close() }
        src.resume()
        source = src
        historicalEnd = currentFileSize(handle)
        offset = historicalEnd > initialTailBytes ? historicalEnd - initialTailBytes : 0
        lines = TranscriptLines(discarding: offset > 0)
        parseIncremental()
    }

    private func scheduleParse() {
        guard debounceWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.debounceWork = nil
            self?.parseIncremental()
        }
        debounceWork = work
        queue.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    private func parseIncremental() {
        guard !stopped, let handle = reader else { return }
        let size = currentFileSize(handle)
        if size < offset {
            offset = 0
            historicalEnd = 0
            lines = TranscriptLines()
        }
        guard size > offset else { return }
        let historical = offset < historicalEnd
        let end = min(size, historical ? historicalEnd : size, offset + 256 * 1024)
        var events: [AgentTranscriptEvent] = []
        do {
            try handle.seek(toOffset: offset)
            while offset < end {
                let count = min(64 * 1024, Int(end - offset))
                guard let chunk = try handle.read(upToCount: count), !chunk.isEmpty else { break }
                offset += UInt64(chunk.count)
                lines.append(chunk) { events.append(contentsOf: parser.parse(line: $0)) }
            }
        } catch { return }
        if !events.isEmpty {
            let callback = onEvents
            DispatchQueue.main.async { callback(events, historical) }
        }
        // Yield to cancellation and other file events between bounded batches.
        if offset < size { scheduleParse() }
    }

    private func currentFileSize(_ handle: FileHandle) -> UInt64 {
        var st = stat()
        guard fstat(handle.fileDescriptor, &st) == 0 else { return 0 }
        return UInt64(max(0, st.st_size))
    }
}
