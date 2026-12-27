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
# Uses only what macOS itself ships (bash and perl), no developer tools.
SOCKET="$HOME/.dallang/events.sock"
[ -S "$SOCKET" ] && [ -x /usr/bin/perl ] || exit 0
[ "${DALLANG_INTERNAL:-}" = 1 ] && exit 0
unset PERL5OPT PERL5LIB PERL_UNICODE PERLIO
# Keep the hook's real stdin (the hook JSON) on fd 3; the program takes fd 0.
exec /usr/bin/perl - "${1:-claude}" "$SOCKET" 3<&0 2>/dev/null <<'DALLANG_PL'
use strict;
use Socket;

my ($provider, $socket_path) = @ARGV;
my %STATUS = (
    UserPromptSubmit => "processing", PreToolUse => "running_tool",
    PostToolUse => "processing", PostToolUseFailure => "processing",
    PreCompact => "compacting", Stop => "waiting_for_input",
    SubagentStart => "processing", SubagentStop => "subagent_done",
    Interrupt => "interrupted", StopFailure => "failed",
    PostToolBatch => "processing", PostCompact => "processing",
    PermissionRequest => "permission_request", SessionStart => "session_start",
    SessionEnd => "ended", Notification => "notification",
);

# Splits one JSON object into its fields without decoding them: prompts and
# tool output are skipped over, never copied. Values stay raw JSON text.
sub skip_string {    # pos is behind the opening quote
    while ($_[0] =~ /["\\]/g) {
        return 1 if substr($_[0], pos($_[0]) - 1, 1) eq '"';
        pos($_[0]) = pos($_[0]) + 1;
    }
    return 0;
}

sub skip_value {
    if ($_[0] =~ /\G"/gc) { return skip_string($_[0]) }
    if ($_[0] =~ /\G[\{\[]/gc) {
        my $depth = 1;
        while ($_[0] =~ /["\{\}\[\]]/g) {
            my $c = substr($_[0], pos($_[0]) - 1, 1);
            if ($c eq '"') { skip_string($_[0]) or return 0 }
            elsif ($c eq '{' || $c eq '[') { $depth++ }
            elsif (--$depth == 0) { return 1 }
        }
        return 0;
    }
    return $_[0] =~ /\G[^\s,\]\}]+/gc;
}

sub fields {
    my %found;
    pos($_[0]) = 0;
    $_[0] =~ /\G\s*\{/gc or return \%found;
    while ($_[0] =~ /\G\s*,?\s*"/gc) {
        my $start = pos($_[0]);
        skip_string($_[0]) or last;
        my $key = substr($_[0], $start, pos($_[0]) - $start - 1);
        $_[0] =~ /\G\s*:\s*/gc or last;
        $start = pos($_[0]);
        skip_value($_[0]) or last;
        my $length = pos($_[0]) - $start;
        $found{$key} = $length <= 16384 ? substr($_[0], $start, $length) : undef;
    }
    return \%found;
}

# A plain JSON string is passed on as it is; anything else becomes null.
sub text {
    my ($raw) = @_;
    return defined $raw && $raw =~ /\A"[^\x00-\x1f]*"\z/ ? $raw : "null";
}

open(my $input, "<&=", 3) or exit 0;
binmode $input;
my $json = do { local $/; <$input> };
$json = "" unless defined $json;
my $data = fields($json);

my ($event) = text($data->{hook_event_name}) =~ /\A"(\w+)"\z/;
exit 0 unless defined $event && exists $STATUS{$event};
$SIG{ALRM} = sub { exit 0 };
$SIG{PIPE} = "IGNORE";
alarm 6;

# Walk up the parent processes (at most 8) to the claude or codex that ran us.
my $needle = $provider eq "claude" ? "claude" : "codex";
my ($agent_pid, $tty, $interactive) = (undef, "", 1);
my %table;
if (open(my $ps, "-|", "/bin/ps", "-axo", "pid=,ppid=,tty=,command=")) {
    while (my $line = <$ps>) {
        $table{$1} = [$2, $3, $4] if $line =~ /^\s*(\d+)\s+(\d+)\s+(\S+)\s+(.*?)\s*$/;
    }
    close $ps;
}
my $pid = getppid();
for (1 .. 8) {
    my $entry = $table{$pid} or last;
    my ($parent, $terminal, $command) = @$entry;
    my $lower = lc $command;
    # Our own hook chain: keep climbing.
    if (index($lower, "/.dallang/dallang-hook.sh") < 0) {
        my @words = grep { defined } (split(" ", $lower))[0 .. 2];
        if (grep { m{([^/]*)\z} && index($1, $needle) >= 0 } @words) {
            my $padded = " $command ";
            $agent_pid = $pid;
            $tty = $terminal;
            $interactive = 0 if index($padded, " -p ") >= 0 || index($padded, " --print") >= 0
                || ($needle eq "codex" && index($padded, " exec ") >= 0);
            last;
        }
        last if $parent <= 1 || $parent == $pid;
    }
    $pid = $parent;
}

my @batch;
if (defined $data->{tool_calls} && $data->{tool_calls} =~ /\G\s*\[/gc) {
    while ($data->{tool_calls} =~ /\G\s*,?\s*(?=[^\s,\]])/gc) {
        my $start = pos($data->{tool_calls});
        skip_value($data->{tool_calls}) or last;
        my $end = pos($data->{tool_calls});
        my $call = substr($data->{tool_calls}, $start, $end - $start);
        my $id = text(fields($call)->{tool_use_id});
        push @batch, $id if $id ne "null" && $id ne '""';
        pos($data->{tool_calls}) = $end;
    }
}

my $tool = text($data->{tool_name});
$tool = "null" unless $tool =~ /\A"(?:Agent|Task|Bash)"\z/;
my $session = text($data->{session_id});
$session = '""' if $session eq "null";
my @out = (
    '"provider":"' . ($needle eq "claude" ? "claude" : "codex") . '"',
    '"session_id":' . $session,
    '"event":"' . $event . '"',
    '"status":"' . $STATUS{$event} . '"',
    '"interactive":' . ($interactive ? "true" : "false"),
    '"v":2',
    '"tool":' . $tool,
    '"batch":[' . join(",", @batch) . ']',
);
for my $key (qw(transcript_path cwd agent_id prompt_id parent_tool_use_id notification_type tool_use_id)) {
    push @out, "\"$key\":" . text($data->{$key});
}
push @out, "\"${needle}_process_id\":$agent_pid" if defined $agent_pid;
push @out, '"codex_origin":"' . ($tty =~ /\A\??\??\z/ ? "desktop" : "cli") . '"' if $needle eq "codex";

alarm 1;
socket(my $server, PF_UNIX, SOCK_STREAM, 0) or exit 0;
connect($server, pack_sockaddr_un($socket_path)) or exit 0;
my $message = "{" . join(",", @out) . "}\n";
while (length $message) {
    my $sent = syswrite($server, $message) or last;
    substr($message, 0, $sent) = "";
}
exit 0;
DALLANG_PL
"""#
}
