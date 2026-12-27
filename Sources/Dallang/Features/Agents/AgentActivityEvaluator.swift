import Foundation

/// One record per provider/session. Turn IDs are opaque and may be absent.
struct AgentActivityEvaluator: Equatable {
    struct Worker: Equatable {
        var phase: AgentSessionState = .idle
        var tools: [String: Date] = [:]
        var pending: [String: Date] = [:]
        var suspect: Set<String> = []
        var delegations: Set<String> = []
        var parentTool: String?
        var beforeCompact: AgentSessionState?
        var updated = Date.distantPast
        var turn: String?
    }
    private var workers: [String: Worker] = [:]
    private var closed: [String] = []
    private var retired: [String] = []

    private(set) var interrupted = false
    private var reopenable: String?
    var stalled: Bool { workers.values.contains { !$0.suspect.isEmpty } }

    func needsApproval(at now: Date) -> Bool {
        workers.values.contains { $0.pending.values.contains { now.timeIntervalSince($0) < 10800 } }
    }

    mutating func interrupt() {
        if let turn = workers["main"]?.turn { closed = Array((closed + [turn]).suffix(20)) }
        retired = Array((retired + workers.keys.filter { $0 != "main" }).suffix(64))
        workers.removeAll()
        reopenable = nil
        interrupted = true
    }

    mutating func checkTools(at now: Date, hasChildren: () -> Bool?) {
        // A shell is supporting evidence only for an already open tool.
        let snapshot = workers
        var shell: Bool?
        for (id, var w) in snapshot where !w.tools.isEmpty {
            guard w.tools.values.contains(where: { now.timeIntervalSince($0) >= 600 }) else { continue }
            let others = snapshot.filter { $0.key != id }
            if others.values.contains(where: { now.timeIntervalSince($0.updated) < 600 }) { continue }
            for (key, start) in w.tools where now.timeIntervalSince(start) >= 600 {
                if w.delegations.contains(key), others.contains(where: { other in
                    other.key != "main" && (other.value.parentTool == key || other.value.parentTool == nil) && (now.timeIntervalSince(other.value.updated) < 1800 ||
                        other.value.tools.values.contains { now.timeIntervalSince($0) < 10800 })
                }) { continue }
                if shell == nil { shell = hasChildren() ?? true }
                guard shell == false else { continue }
                w.suspect.insert(key)
                w.tools[key] = nil
            }
            if w.tools.isEmpty && !w.suspect.isEmpty { w.phase = .waitingForInput }
            workers[id] = w
        }
    }

    mutating func expirePermissions(at now: Date) {
        for (id, var w) in workers where !w.pending.isEmpty {
            w.pending = w.pending.filter { now.timeIntervalSince($0.value) < 10800 }
            if w.pending.isEmpty && w.phase == .permissionRequest { w.phase = .idle }
            workers[id] = w
        }
    }

    mutating func accept(_ e: AgentHookEnvelope, now: Date = Date()) -> Bool {
        let id = e.agentID
        let main = id == "main"
        var w = workers[id] ?? Worker()
        if e.event == "SessionEnd" { interrupt(); return true }
        if interrupted && !["SessionStart", "UserPromptSubmit"].contains(e.event) { return false }
        if retired.contains(id) { return false }
        var reopened = false
        if let turn = e.promptID {
            if main && closed.contains(turn) {
                guard reopenable == turn, ["PreToolUse", "PostToolUse"].contains(e.event) else { return false }
                closed.removeAll { $0 == turn }
                reopenable = nil
                reopened = true
            }
            if main && e.event != "UserPromptSubmit", let current = w.turn, current != turn { return false }
            w.turn = turn
        }
        let tool = e.toolUseId ?? "_"
        switch e.event {
        case "SessionStart":
            guard workers.isEmpty else { return false }
            interrupted = false
            return true
        case "UserPromptSubmit":
            interrupted = false
            if main {
                reopenable = nil
                if let old = workers[id]?.turn, old != e.promptID { closed.append(old) }
                if workers[id]?.turn != e.promptID || e.promptID == nil {
                    retired = Array((retired + workers.keys.filter { $0 != "main" }).suffix(64))
                    workers.removeAll()
                }
            }
            w = Worker(phase: .working, turn: e.promptID)
        case "SubagentStart":
            guard !main else { return false }
            if let parent = workers["main"] {
                let claimed = Set(workers.values.compactMap(\.parentTool))
                let available = parent.delegations.subtracting(claimed)
                if let key = e.parentToolID, parent.delegations.contains(key) {
                    w.parentTool = key
                } else if available.count == 1 {
                    w.parentTool = available.first
                }
            }
            w.phase = .working
        case "SubagentStop":
            guard !main else { return false }
            workers[id] = nil
            retired = Array((retired + [id]).suffix(64))
            return true
        case "PreToolUse":
            w.pending[tool] = nil
            w.suspect.remove(tool)
            if e.tool == "Task" || e.tool == "Agent" { w.delegations.insert(tool) }
            w.tools[tool] = now; w.phase = .runningTool
        case "PostToolUse", "PostToolUseFailure", "PostToolBatch":
            let keys = e.event == "PostToolBatch" ? e.batch : [tool]
            var matched = reopened
            for key in keys {
                if w.tools.removeValue(forKey: key) != nil { matched = true }
                w.delegations.remove(key)
                if w.suspect.remove(key) != nil { matched = true }
                if w.pending.removeValue(forKey: key) != nil { matched = true }
            }
            // Some permission hooks lack an ID. Pair only an unambiguous completion.
            if !matched && e.event != "PostToolBatch" && w.tools.isEmpty && w.pending.count == 1 &&
                (tool == "_" || w.pending["_"] != nil) {
                w.pending.removeAll()
                matched = true
            }
            guard matched else { return false }
            if w.tools.isEmpty { w.pending["_"] = nil }
            w.phase = w.pending.isEmpty ? .working : .permissionRequest
        case "PermissionRequest":
            let key = e.toolUseId ?? (w.tools.count == 1 ? w.tools.keys.first : nil) ?? "_"
            w.tools[key] = nil
            w.pending[key] = w.pending[key] ?? now
            w.phase = .permissionRequest
        case "PreCompact":
            w.beforeCompact = w.beforeCompact ?? w.phase
            w.phase = .compacting
        case "PostCompact":
            if w.phase == .compacting { w.phase = w.beforeCompact ?? .idle }
            w.beforeCompact = nil
        case "Notification":
            switch e.notificationType {
            case "permission_prompt":
                guard !needsApproval(at: now) else { return false }
                if w.pending.isEmpty, w.tools.count == 1, let key = w.tools.keys.first {
                    w.tools[key] = nil
                    w.pending[key] = w.pending[key] ?? now
                }
                if w.pending.isEmpty { w.pending["_"] = now }
                w.phase = .permissionRequest
            case "elicitation_dialog":
                w.phase = .waitingForInput
                w.tools.removeAll()
                w.delegations.removeAll()
            case "agent_completed", "idle_prompt", "agent_needs_input":
                guard w.pending.isEmpty else { return false }
                w.phase = .waitingForInput
            default: return false
            }
        case "Interrupt", "StopFailure":
            interrupt()
            return true
        case "Stop":
            if main, let turn = w.turn { closed.append(turn); reopenable = turn }
            w = Worker(phase: .waitingForInput)
        default: return false
        }
        closed = Array(closed.suffix(20))
        w.updated = now
        workers[id] = w
        return true
    }

    func state(at now: Date) -> AgentSessionState {
        if needsApproval(at: now) { return .permissionRequest }
        let active = execution(at: now)
        if active.isBusy { return active }
        return workers.values.contains { $0.phase == .waitingForInput } ? .waitingForInput : .idle
    }

    // Displaying a permission prompt must not cancel another worker's assertion.
    func execution(at now: Date) -> AgentSessionState {
        let childPending = Set(workers.values.compactMap { $0.pending.isEmpty ? nil : $0.parentTool })
        var result: AgentSessionState = .idle
        for (id, w) in workers {
            if w.tools.contains(where: { key, start in
                !(id == "main" && childPending.contains(key) && w.delegations.contains(key)) &&
                    now.timeIntervalSince(start) < 10800
            }) { return .runningTool }
            if w.phase.isBusy && w.phase != .runningTool && now.timeIntervalSince(w.updated) < (id == "main" ? 600 : 1800) {
                result = w.phase
            }
        }
        return result
    }
}

#if os(macOS)
import Darwin
enum AgentProcessProbe {
    static func hasShell(_ pid: pid_t) -> Bool? {
        var ids = [pid_t](repeating: 0, count: 256)
        let size = Int32(ids.count * MemoryLayout<pid_t>.stride)
        let count = proc_listchildpids(pid, &ids, size)
        guard count >= 0 else { return nil }
        // sandbox-exec wraps sandboxed commands (Codex, Claude Code sandbox).
        let shells: Set<String> = ["bash", "sh", "zsh", "fish", "ksh", "dash", "sandbox-exec"]
        for child in ids.prefix(Int(count)) where child > 0 {
            var info = proc_bsdinfo()
            let bytes = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(child, PROC_PIDTBSDINFO, 0, &info, bytes) == bytes else { continue }
            let name = withUnsafeBytes(of: &info.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if shells.contains(name) { return true }
        }
        return false
    }

    static func hasChildren(_ pid: pid_t) -> Bool? {
        var child: pid_t = 0
        let result = proc_listchildpids(pid, &child, Int32(MemoryLayout<pid_t>.size))
        return result < 0 ? nil : result > 0
    }
}
#endif
