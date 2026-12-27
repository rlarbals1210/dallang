import AppKit
import ApplicationServices

/// Experimental, disabled by default. Never enable accessibility, inspect text values or log labels.
enum ClaudeDesktopActivity {
    static let key = "agents.claudeDesktopDetection"
    private static let labels: Set<String> = [
        "stop response", "stop generating", "stop streaming", "stop generation",
        "stop task", "응답 중지", "응답 생성 중지", "생성 중지", "작업 중지"
    ]

    static func generating(pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.08)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
        var stack = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        var remaining = 450
        while let element = stack.popLast(), remaining > 0, ProcessInfo.processInfo.systemUptime < deadline {
            remaining -= 1
            guard let role = attribute(element, kAXRoleAttribute) as? String else { continue }
            if role == kAXButtonRole {
                for key in [kAXDescriptionAttribute, kAXTitleAttribute] {
                    if let label = attribute(element, key) as? String,
                       labels.contains(label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)),
                       (attribute(element, kAXEnabledAttribute) as? Bool) != false { return true }
                }
            } else if ![kAXStaticTextRole, kAXTextFieldRole, kAXTextAreaRole, kAXImageRole].contains(role),
                      let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                stack.append(contentsOf: children.suffix(100))
            }
        }
        return false
    }
}
