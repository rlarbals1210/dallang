import Foundation

/// Reads the Codex limits by asking the installed Codex itself: `codex
/// app-server`, the documented JSONL protocol, method `account/rateLimits/read`.
/// No thread is started and no model runs, so asking costs no usage.
enum CodexUsageClient {
    static func codexPath() -> String? {
        let home = NSHomeDirectory()
        return JSONLineProcess.installed([
            // The desktop app updates itself, so prefer its copy.
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(home)/.local/bin/codex",
            "\(home)/.npm-global/bin/codex",
        ])
    }

    /// Blocking — call off the main actor.
    static func fetch(path: String? = codexPath(), timeout: TimeInterval = 20) -> UsageOutcome {
        guard let path else { return .notInstalled }
        guard let codex = JSONLineProcess(path: path, arguments: ["app-server"], timeout: timeout) else { return .failed }
        defer { codex.close() }

        func reply(to id: Int) -> [String: Any]? {
            codex.next { $0["id"] as? Int == id && $0["method"] == nil }
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        guard codex.send(["method": "initialize", "id": 0, "params": [
                  "clientInfo": ["name": "dallang", "title": "Dallang", "version": version]]]),
              let hello = reply(to: 0), hello["result"] != nil,
              codex.send(["method": "initialized", "params": [String: Any]()]),
              codex.send(["method": "account/rateLimits/read", "id": 1]),
              let answer = reply(to: 1)
        else { return .failed }
        return parse(answer)
    }

    static func parse(_ answer: [String: Any]) -> UsageOutcome {
        if let error = answer["error"] as? [String: Any] {
            // Codex reports most problems with the same code; only the text
            // differs. It can quote the server's reply, so never show or log it.
            let text = (error["message"] as? String ?? "").lowercased()
            if text.contains("failed: 429") { return .limited }
            if text.contains("failed: 401") || text.contains("authentication required")
                || text.contains("sign in again") { return .needsLogin }
            if text.contains("unknown variant") { return .outdated }
            return .failed
        }
        guard let result = answer["result"] as? [String: Any],
              let limits = (result["rateLimitsByLimitId"] as? [String: Any])?["codex"] as? [String: Any]
                ?? result["rateLimits"] as? [String: Any]
        else { return .failed }

        func window(_ key: String, _ id: String, _ label: String) -> AgentUsageWindow? {
            guard let fields = limits[key] as? [String: Any],
                  let percent = UsageValue.number(fields["usedPercent"]),
                  percent.isFinite, percent >= 0 else { return nil }
            return AgentUsageWindow(id: id, label: label, percent: min(percent, 100),
                                    resetsAt: UsageValue.date(fields["resetsAt"]))
        }
        let weekly = window("secondary", "secondary_window", "주간")
        // A plan with only a weekly limit reports it as the first window.
        let minutes = UsageValue.number((limits["primary"] as? [String: Any])?["windowDurationMins"]) ?? 0
        let first = weekly == nil && minutes > 1440
            ? window("primary", "secondary_window", "주간")
            : window("primary", "primary_window", "5시간")
        return .loaded(UsageReading(
            windows: [first, weekly].compactMap { $0 },
            credits: UsageValue.number((limits["credits"] as? [String: Any])?["balance"]),
            plan: limits["planType"] as? String))
    }
}
