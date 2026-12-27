"""Compile an isolated test executable. Never start AppDelegate or install hooks."""
import os, pathlib, subprocess, tempfile, sys
P = pathlib.Path
root = P(__file__).resolve().parents[2]
if sys.argv[1:] == ['--manifest']:
    # Same format as sorted shasum -a 256 output. No build, Git or local agent data required.
    import hashlib
    files = [root / name for name in ('.gitignore', 'LICENSE', 'Package.resolved', 'Package.swift',
                                       'README.md')]
    for name in ('Sources', 'Resources', 'Tests', 'scripts', 'docs'):
        files.extend(p for p in (root / name).rglob('*')
                     if not p.is_symlink() and p.is_file() and p.name != '.DS_Store' and '__pycache__' not in p.parts)
    digest = hashlib.sha256()
    for p in sorted(files, key=lambda p: p.relative_to(root).as_posix()):
        if p.is_symlink():
            sys.exit('Unexpected symlink in manifest')
        h = hashlib.sha256(p.read_bytes()).hexdigest()
        digest.update(f"{h}  {p.relative_to(root).as_posix()}\n".encode())
    print(len(files), digest.hexdigest())
    sys.exit(0)

release = root / ".build/release"
with tempfile.TemporaryDirectory(dir='/private/tmp') as tmp:
    base = P(tmp)
    sources = []
    offline = '--offline' in sys.argv
    for path in (root / 'Sources/Dallang').rglob('*.swift'):
        if path.name == 'DallangApp.swift':
            continue
        code = path.read_text().replace('private static func discoverClaude(', 'static func discoverClaude(')
        if path.stem in ('AgentSessionStore', 'AgentUsageManager', 'NotchAlertCoordinator'):
            # Give the test entry point access to the same private methods.
            code = code.replace('private func ', 'func ').replace('private static func ', 'static func ')
            for key in ['offline', 'networkFailures','lastAttempt','rateLimited','backoffUntil','completionTasks','hud']:
                code = code.replace('private var ' + key + ':', 'var ' + key + ':').replace('private var ' + key + ' =', 'var ' + key + ' =')
        if path.stem == 'AgentNotifier':
            # Keep eligibility/transition logic but intercept the OS notification.
            code = code.replace('private var lastNotified:', 'var deliveries = [String]()\n    private var lastNotified:')
            code = code.replace('guard settings.agentsNotifyOnAttention else { break }','')
            code = code.replace('        // Muted while', '        deliveries.append(title); return ()\n        // Muted while')
        if path.stem == 'AgentUsageManager':
            code = code.replace('private(set) var claudeUsage:', 'var claudeUsage:')
            # Stop immediately before asking the installed CLIs.
            marker = 'lastAttempt[provider] = Date()'
            assert code.count(marker) == 1
            code = code.replace(marker, marker + '\n        return')
        if path.stem == 'AgentHookInstaller':
            code = code.replace('FileManager.default.homeDirectoryForCurrentUser','URL(fileURLWithPath: ProcessInfo.processInfo.environment["DALLANG_FIXTURE"]!)')
        if path.stem == 'ActivityTests':
            continue
        if path.stem in ('AgentSocketServer', 'AgentSessionStore', 'AgentTranscriptTailer', 'TerminalNotify'):
            code = code.replace('NSHomeDirectory()', '"' + tmp + '"')
        if path.stem == 'TerminalNotify':
            code = code.replace('Bundle.main.bundleIdentifier ?? "io.github.rlarbals1210.dallang"', '"dallang.tests.' + base.name + '"')
            code = code.replace('UserDefaults.standard', 'UserDefaults(suiteName: "dallang.tests.' + base.name + '")!')
        output = base / path.name
        output.write_text(code)
        sources.append(str(output))
    exe = base/'regression'
    subprocess.run(['swiftc','-swift-version','5','-whole-module-optimization','-Onone','-suppress-warnings',
        '-module-cache-path',str(base/'module-cache'),'-I', str(release/'Modules'),'-L',str(release),'-lMediaRemoteAdapter','-Xlinker','-rpath','-Xlinker',str(release),
        *sources, str(P(__file__).with_name('Regression.swift')), str(P(__file__).with_name('SecurityChecks.swift')), '-o',str(exe)],check=True)
    env = dict(os.environ, DALLANG_FIXTURE=tmp, CLAUDE_CONFIG_DIR=str(base/'.claude'),
               CODEX_HOME=str(base/'.codex'), DALLANG_OFFLINE_TEST='1' if offline else '0',
               CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC='1', DISABLE_AUTOUPDATER='1')
    # Own session: with a controlling terminal, the interactive zsh check would
    # be a background job and get stopped (SIGTTIN) until the timeout.
    subprocess.run([str(exe)], cwd=tmp, env=env, check=True, timeout=50, start_new_session=True)
    if offline:
        print('Offline: skipped live Claude doctor')
        sys.exit(0)
    result = subprocess.run(['claude','doctor'],cwd=tmp,env=env,text=True,capture_output=True,timeout=25)
    lines=(result.stdout+result.stderr).splitlines()
    print('isolated doctor exit',result.returncode)
    assert result.returncode == 0 and not any('Invalid settings' in x or 'hooks.' in x for x in lines)
    print('PASS no hook warnings in temporary settings')
    print('\n'.join(x[:240] for x in lines if any(k in x.lower() for k in ['invalid settings','warning','hooks.', 'healthy','config install method','no issues','no problems'])))
