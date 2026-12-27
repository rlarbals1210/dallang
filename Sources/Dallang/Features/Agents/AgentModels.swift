import Foundation

// MARK: - Provider

/// Which coding agent produced a session.
enum AgentProvider: String, Codable, CaseIterable, Hashable {
    case claude
    case codex

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        }
    }
}

/// How a Codex session was launched (affects jump-to-session behavior).
enum AgentCodexOrigin: String, Codable {
    case cli
    case desktop
}

// MARK: - Session state

enum AgentSessionState: String, Codable {
    case idle
    case working
    case runningTool
    case waitingForInput
    case permissionRequest
    case compacting
    case ended

    /// True when the user should look at this session.
    var needsAttention: Bool {
        self == .waitingForInput || self == .permissionRequest
    }

    /// True while the agent is actively doing something.
    var isBusy: Bool {
        self == .working || self == .runningTool || self == .compacting
    }
}

// MARK: - Tool events

struct AgentToolEvent: Identifiable, Equatable {
    enum Status: String {
        case running
        case success
        case error
    }

    /// Stable id: the tool_use_id / call_id when known, otherwise a UUID.
    let id: String
    var name: String
    var status: Status
    var timestamp: Date
}

// MARK: - Session

struct AgentSession: Identifiable, Equatable {
    static func == (lhs: AgentSession, rhs: AgentSession) -> Bool { lhs.id == rhs.id && lhs.revision == rhs.revision }

    let provider: AgentProvider
    let sessionId: String

    var cwd: String = ""
    var model: String?
    /// Claude permission mode: default / plan / acceptEdits / auto / dontAsk / bypassPermissions.
    var permissionMode: String?
    /// nil = unknown (e.g. discovered from transcripts, no hook seen yet).
    var interactive: Bool?
    /// PID of the `claude` / `codex` process, when the hook could find it.
    var processID: pid_t?
    var transcriptPath: String?

    var state: AgentSessionState = .idle
    var lastActivity: Date = Date()
    /// Set once the session went beyond `AgentSessionStore.idleCutoff` without activity.
    var isStale: Bool = false
    var endedAt: Date?

    /// Ring buffer of the most recent tool events (max 20, oldest first).
    var toolEvents: [AgentToolEvent] = []

    var activity = AgentActivityEvaluator()
    var lastPromptAt: Date?
    var running = false
    var processStart: UInt64?
    var processName: String?

    var tokensUsed: Int?
    var contextWindow: Int?

    var codexOrigin: AgentCodexOrigin?

    /// Bumped on every mutation so SwiftUI diffing stays cheap.
    var revision: Int = 0

    var id: String { AgentSession.key(provider: provider, sessionId: sessionId) }

    var projectName: String {
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty ? provider.displayName : name
    }

    /// 0…1 context fill when both numbers are known.
    var contextFraction: Double? {
        guard let used = tokensUsed, let window = contextWindow, window > 0 else { return nil }
        return min(1.0, Double(used) / Double(window))
    }

    static func key(provider: AgentProvider, sessionId: String) -> String {
        "\(provider.rawValue):\(sessionId)"
    }

    mutating func appendToolEvent(_ event: AgentToolEvent) {
        if let idx = toolEvents.firstIndex(where: { $0.id == event.id }) {
            toolEvents[idx] = event
        } else {
            toolEvents.append(event)
            if toolEvents.count > 20 { toolEvents.removeFirst(toolEvents.count - 20) }
        }
    }

    mutating func finishToolEvent(id: String, success: Bool) {
        guard let idx = toolEvents.firstIndex(where: { $0.id == id }) else { return }
        if toolEvents[idx].status == .running {
            toolEvents[idx].status = success ? .success : .error
        }
    }
}

// MARK: - Hook envelope (socket payload)

/// One decoded JSON line received from the hook script over ~/.dallang/events.sock.
struct AgentHookEnvelope {
    let provider: AgentProvider
    let sessionId: String
    let event: String
    let status: String

    let transcriptPath: String?
    let cwd: String?
    let interactive: Bool?
    let permissionMode: String?
    let tool: String?
    let toolUseId: String?
    let processID: pid_t?
    let codexOrigin: AgentCodexOrigin?
    let model: String?
    /// Notification hook matcher / notification_type passthrough
    /// (agent_needs_input, agent_completed, permission_prompt, idle_prompt, …).
    let notificationType: String?
    let agentID: String
    let promptID: String?
    let parentToolID: String?
    let batch: [String]

    init?(json: [String: Any]) {
        guard
            let providerRaw = json["provider"] as? String,
            let provider = AgentProvider(rawValue: providerRaw),
            let sessionId = json["session_id"] as? String, !sessionId.isEmpty,
            let event = json["event"] as? String
        else { return nil }

        self.provider = provider
        self.sessionId = sessionId
        self.event = event
        agentID = json["agent_id"] as? String ?? "main"
        promptID = json["prompt_id"] as? String
        parentToolID = json["parent_tool_use_id"] as? String
        batch = json["batch"] as? [String] ?? []
        self.status = (json["status"] as? String) ?? "processing"
        self.transcriptPath = json["transcript_path"] as? String
        self.cwd = json["cwd"] as? String
        self.interactive = json["interactive"] as? Bool
        self.permissionMode = json["permission_mode"] as? String
        self.tool = json["tool"] as? String
        self.toolUseId = json["tool_use_id"] as? String
        if let pid = json["claude_process_id"] as? Int ?? json["codex_process_id"] as? Int {
            self.processID = pid > 1 ? pid_t(exactly: pid) : nil
        } else {
            self.processID = nil
        }
        self.codexOrigin = (json["codex_origin"] as? String).flatMap(AgentCodexOrigin.init(rawValue:))
        self.model = json["model"] as? String
        self.notificationType = json["notification_type"] as? String
    }

    init?(jsonLine data: Data) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.init(json: obj)
    }
}
