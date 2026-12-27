import Foundation

/// Version 2 reports lifecycle metadata only, without prompts or replies.
enum AgentHookScript {

    /// Marker every installed hook command must contain — used for idempotent
    /// install and prune-only-ours uninstall.
    static let marker = "/.dallang/dallang-hook.sh"

    static let scriptFileName = "dallang-hook.sh"

    static let text: String = #"""
#!/bin/bash
# dallang-hook.sh — Dallang agent-session hook (marker: dallang)
# Installed and managed by Dallang.app. Do not edit; reinstalling overwrites.
# Usage: dallang-hook.sh [claude|codex]
SOCKET="$HOME/.dallang/events.sock"
[ -S "$SOCKET" ] || exit 0
PROVIDER="${1:-${AGENTNOOK_PROVIDER:-claude}}"
command -v /usr/bin/python3 >/dev/null 2>&1 || exit 0
# Keep the hook's real stdin (the hook JSON) on fd 3; the heredoc takes fd 0.
exec 3<&0
/usr/bin/python3 - "$PROVIDER" "$SOCKET" <<'AGENTNOOK_PY'
import json, os, re, socket, subprocess, sys

provider = sys.argv[1] if len(sys.argv) > 1 else "claude"
sock_path = sys.argv[2] if len(sys.argv) > 2 else os.path.expanduser("~/.dallang/events.sock")

STATUS_MAP = {
    "UserPromptSubmit": "processing",
    "PreToolUse": "running_tool",
    "PostToolUse": "processing",
    "PostToolUseFailure": "processing",
    "PreCompact": "compacting",
    "Stop": "waiting_for_input",
    "SubagentStart": "processing",
    "SubagentStop": "subagent_done",
    "Interrupt": "interrupted",
    "StopFailure": "failed",
    "PostToolBatch": "processing",
    "PostCompact": "processing",
    "PermissionRequest": "permission_request",
    "SessionStart": "session_start",
    "SessionEnd": "ended",
    "Notification": "notification",
}


def find_agent_process(needle):
    """Walk the parent-PID chain (max 8 hops) looking for the claude/codex
    process. Returns (pid, tty, interactive) or (None, "", True)."""
    try:
        out = subprocess.run(
            ["/bin/ps", "-axo", "pid=,ppid=,tty=,command="],
            capture_output=True, text=True, timeout=5,
        ).stdout
    except Exception:
        return None, "", True
    table = {}
    for line in out.splitlines():
        parts = line.split(None, 3)
        if len(parts) < 4:
            continue
        try:
            pid_i = int(parts[0]); ppid_i = int(parts[1])
        except ValueError:
            continue
        table[pid_i] = (ppid_i, parts[2], parts[3])
    pid = os.getppid()
    for _ in range(8):
        entry = table.get(pid)
        if entry is None:
            return None, "", True
        ppid_i, tty, cmd = entry
        lower = cmd.lower()
        if "/.dallang/dallang-hook.sh" in lower or lower.startswith("/usr/bin/python3"):
            # our own hook chain — keep climbing
            pid = ppid_i
            continue
        argv = cmd.split()
        hit = False
        for tok in argv[:3]:
            base = os.path.basename(tok).lower()
            if needle in base:
                hit = True
                break
        if hit:
            padded = " " + cmd + " "
            interactive = not (" -p " in padded or " --print" in padded
                               or " exec " in padded and needle == "codex")
            return pid, tty, interactive
        if ppid_i in (0, 1) or ppid_i == pid:
            return None, "", True
        pid = ppid_i
    return None, "", True


def main():
    try:
        raw = os.fdopen(3, "r").read()
    except Exception:
        raw = ""
    try:
        data = json.loads(raw) if raw.strip() else {}
    except Exception:
        data = {}
    if not isinstance(data, dict):
        data = {}

    event = data.get("hook_event_name") or ""
    if event not in STATUS_MAP or os.getenv("DALLANG_INTERNAL") == "1": return
    status = STATUS_MAP[event]

    needle = "claude" if provider == "claude" else "codex"
    agent_pid, tty, interactive = find_agent_process(needle)

    payload = {
        "provider": provider,
        "session_id": data.get("session_id") or "",
        "event": event,
        "status": status,
        "transcript_path": data.get("transcript_path"),
        "cwd": data.get("cwd"),
        "interactive": interactive,
        "v": 2,
        "agent_id": data.get("agent_id"),
        "prompt_id": data.get("prompt_id"),
        "parent_tool_use_id": data.get("parent_tool_use_id"),
        "notification_type": data.get("notification_type"),
        "tool": data.get("tool_name") if data.get("tool_name") in ("Agent", "Task", "Bash") else None,
        "tool_use_id": data.get("tool_use_id"),
        "batch": [c["tool_use_id"] for c in (data.get("tool_calls") or []) if isinstance(c,dict) and c.get("tool_use_id")],
    }
    if agent_pid is not None:
        key = "claude_process_id" if provider == "claude" else "codex_process_id"
        payload[key] = agent_pid
    if provider == "codex":
        payload["codex_origin"] = "desktop" if tty.strip() in ("??", "?", "") else "cli"

    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(1)
        s.connect(sock_path)
        s.sendall((json.dumps(payload) + "\n").encode("utf-8"))
    except Exception:
        return

    try:
        s.close()
    except Exception:
        pass


try:
    main()
except Exception:
    pass
AGENTNOOK_PY
exit 0
"""#
}
