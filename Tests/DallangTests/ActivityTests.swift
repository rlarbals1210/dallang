import Foundation

@main
final class ActivityTests {
    static func main() {
        ActivityTests().testParallel()
        ActivityTests().testLate()
        ActivityTests().testTimeout()
        ActivityTests().testPermission()
        ActivityTests().testMissingID()
        ActivityTests().testSubagentApproval()
        ActivityTests().testCompact()
        ActivityTests().testReopen()
        ActivityTests().testPermissionTimeout()
        ActivityTests().testOldWorker()
        print("10 activity tests passed")
    }

    private var activity = AgentActivityEvaluator()
    private let now = Date()
    @discardableResult
    private func send(_ event: String, _ agent: String = "main", tool: String? = nil, turn: String? = nil) -> Bool {
        var json = ["provider": "claude", "session_id": "s", "event": event, "agent_id": agent]
        json["tool_use_id"] = tool
        json["prompt_id"] = turn
        return activity.accept(AgentHookEnvelope(json: json)!, now: now)
    }

    func testParallel() {
        send("PreToolUse", tool: "x")
        send("PermissionRequest")
        precondition(!activity.state(at: now).isBusy)
        send("SubagentStart", "a")
        send("SubagentStart", "b")
        send("Stop")
        send("SubagentStop", "a")
        precondition(activity.state(at: now).isBusy)
        send("SubagentStop", "b")
        precondition(!activity.state(at: now).isBusy)
        precondition(!send("PreToolUse", "a"))
    }

    func testLate() {
        send("UserPromptSubmit", turn: "1")
        send("UserPromptSubmit", turn: "2")
        precondition(!send("Stop", turn: "1"))
        precondition(activity.state(at: now).isBusy)
        send("Interrupt", turn: "2")
        precondition(!activity.state(at: now).isBusy)
    }

    func testTimeout() {
        send("PreToolUse", tool: "x")
        precondition(activity.state(at: now.addingTimeInterval(1800)).isBusy)
        precondition(!activity.state(at: now.addingTimeInterval(10801)).isBusy)
        send("StopFailure")
        precondition(!activity.state(at: now).isBusy)
    }

    func testMissingID() {
        send("PermissionRequest")
        precondition(!activity.state(at: now).isBusy)
        send("PostToolUse", tool: "first")
        precondition(activity.state(at: now).isBusy)
        send("PreToolUse", tool: "second")
        send("PermissionRequest")
        send("PostToolUse", tool: "second")
        precondition(activity.state(at: now).isBusy)
    }

    func testPermission() {
        send("PreToolUse", tool: "x")
        send("PreToolUse", tool: "y")
        send("PermissionRequest", tool: "x")
        precondition(activity.state(at: now) == .permissionRequest && activity.execution(at: now).isBusy)
        send("PostToolUse", tool: "y")
        precondition(!activity.state(at: now).isBusy)
        send("PostToolUse", tool: "x")
        precondition(activity.state(at: now).isBusy)
    }

    func testSubagentApproval() {
        send("UserPromptSubmit")
        send("PreToolUse",tool:"task")
        send("SubagentStart","a")
        send("PermissionRequest","a",tool:"1")
        precondition(activity.state(at: now) == .permissionRequest)
        send("PostToolUse","a",tool:"1")
        precondition(activity.state(at: now).isBusy)
    }
    func testCompact() {
        for event in ["SessionStart", "Stop", "UserPromptSubmit"] {
            send(event)
            let prior = activity.state(at: now)
            send("PreCompact")
            send("PostCompact")
            precondition(activity.state(at: now) == prior)
        }
    }
    func testReopen() {
        send("UserPromptSubmit",turn:"a")
        send("Stop",turn:"a")
        precondition(send("PreToolUse",tool:"1",turn:"a"))
        precondition(activity.state(at:now).isBusy)
        send("Stop",turn:"a")
        send("UserPromptSubmit",turn:"b")
        precondition(!send("PreToolUse",tool:"2",turn:"a"))
        send("Stop",turn:"b")
        precondition(send("PostToolUse",tool:"2",turn:"b"))
    }
    func testPermissionTimeout() {
        send("PermissionRequest",tool:"x")
        let later = now.addingTimeInterval(10801)
        activity.expirePermissions(at:later)
        precondition(activity.state(at:later) == .idle)
    }
    func testOldWorker() {
        send("UserPromptSubmit",turn:"1")
        send("SubagentStart","a")
        send("UserPromptSubmit",turn:"2")
        send("Stop",turn:"2")
        precondition(!activity.state(at:now).isBusy)
        precondition(!send("PreToolUse","a"))
    }
}
