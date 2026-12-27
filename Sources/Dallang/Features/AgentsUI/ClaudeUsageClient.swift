import Foundation

/// Reads the Claude plan limits by asking the installed Claude Code itself:
/// the `get_usage` request of its SDK protocol, the data behind `/usage`. No
/// prompt is sent and no model runs, so asking costs no usage. Anthropic still
/// marks this request experimental; if it goes away, the answer is `.outdated`.
enum ClaudeUsageClient {
    static func claudePath() -> String? {
        let home = NSHomeDirectory()
        return JSONLineProcess.installed([
            "\(home)/.local/bin/claude",
            "\(home)/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "\(home)/.npm-global/bin/claude",
        ])
    }

    /// Blocking — call off the main actor. The timeout leaves room for Claude
    /// Code to renew its login; stopping it halfway could lose the new one.
    static func fetch(path: String? = claudePath(), timeout: TimeInterval = 30) -> UsageOutcome {
        guard let path else { return .notInstalled }
        // Leave out the user's settings, hooks, MCP servers and tools: they
        // only slow this down, and no session should be recorded.
        guard let claude = JSONLineProcess(path: path, arguments: [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config", "--tools", "",
        ], timeout: timeout) else { return .failed }
        defer { claude.close() }
        guard claude.send(["type": "control_request", "request_id": "usage",
                           "request": ["subtype": "get_usage", "skip_behaviors": true] as [String: Any]]),
              let answer = claude.next(where: {
                  $0["type"] as? String == "control_response"
                      && ($0["response"] as? [String: Any])?["request_id"] as? String == "usage"
              })
        else { return .failed }
        return parse(answer)
    }

    static func parse(_ answer: [String: Any]) -> UsageOutcome {
        guard let envelope = answer["response"] as? [String: Any] else { return .failed }
        guard envelope["subtype"] as? String == "success" else {
            let text = (envelope["error"] as? String ?? "").lowercased()
            return text.contains("unsupported") ? .outdated : .failed
        }
        guard let usage = envelope["response"] as? [String: Any],
              let available = usage["rate_limits_available"] as? Bool else { return .outdated }
        guard available else { return .needsLogin }
        // Offline, busy and rate limited all arrive as "no limits this time".
        guard let limits = usage["rate_limits"] as? [String: Any] else { return .failed }
        return .loaded(UsageReading(windows: windows(limits), plan: usage["subscription_type"] as? String))
    }

    /// five_hour / seven_day{,_opus,_sonnet} {utilization, resets_at}, plus the
    /// weekly limits of single models.
    static func windows(_ limits: [String: Any]) -> [AgentUsageWindow] {
        var windows: [AgentUsageWindow] = []
        func append(_ id: String, _ label: String, _ percent: Any?, _ reset: Any?) {
            guard !windows.contains(where: { $0.label == label }),
                  let value = percent is NSNull ? 0 : UsageValue.number(percent), value.isFinite, value >= 0
            else { return }
            windows.append(AgentUsageWindow(id: id, label: label, percent: min(value, 100),
                                            resetsAt: UsageValue.date(reset)))
        }
        for (key, label) in [("five_hour", "5시간"), ("seven_day", "주간"),
                             ("seven_day_opus", "주간 · Opus"), ("seven_day_sonnet", "주간 · Sonnet")] {
            guard let window = limits[key] as? [String: Any] else { continue }
            append(key, label, window["utilization"], window["resets_at"])
        }
        for (index, model) in (limits["model_scoped"] as? [[String: Any]] ?? []).enumerated() {
            guard let name = model["display_name"] as? String, !name.isEmpty else { continue }
            append("model-\(index)", "주간 · \(name)", model["utilization"], model["resets_at"])
        }
        for (index, limit) in (limits["limits"] as? [[String: Any]] ?? []).enumerated()
        where limit["kind"] as? String == "weekly_scoped" {
            let model = (limit["scope"] as? [String: Any])?["model"] as? [String: Any]
            guard let name = model?["display_name"] as? String, !name.isEmpty else { continue }
            append("limit-\(index)", "주간 · \(name)", limit["percent"], limit["resets_at"])
        }
        return windows
    }
}
