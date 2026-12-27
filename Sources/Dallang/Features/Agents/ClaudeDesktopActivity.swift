import AppKit
import ApplicationServices

/// Part of "stay awake while AI works". Only looks while the accessibility permission
/// is there; never asks for it, inspects text values or logs labels.
enum ClaudeDesktopActivity {
    static var wanted: Bool { UserDefaults.standard.object(forKey: "awake.autoAgents") as? Bool ?? true }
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
