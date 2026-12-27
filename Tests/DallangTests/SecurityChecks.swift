import AppKit
import Foundation

// Compiled by run-regression.py with all user paths redirected to a disposable directory.
extension Regression {
    static func securityChecks(root: String) async throws {
        let fm = FileManager.default
        let script = AgentHookInstaller.scriptURL
        let claude = AgentHookInstaller.claudeSettingsURL
        let codex = AgentHookInstaller.codexHooksURL
        let installer = AgentHookInstaller.shared
        guard AgentSocketServer.socketPath.hasPrefix(root + "/"),
              TerminalNotify.zshrcURL.path.hasPrefix(root + "/"),
              TranscriptFile.root(.claude).hasPrefix(root + "/"),
              TranscriptFile.root(.codex).hasPrefix(root + "/") else { exit(2) }
        try transcriptLocations(root: root)
        installer.install(.claude)
        check(TranscriptFile.location(.claude).home != TranscriptFile.location(.claude).directory &&
              installer.claudeState == .installed, "linked Claude home installs via resolved directory")
        check(!fm.fileExists(atPath: codex.deletingLastPathComponent().path) &&
              installer.claudeState == .installed, "no Codex home created for Claude-only user")
        installer.uninstall(.claude)
        try fm.removeItem(at: claude)
        for url in [claude, codex] {
            let provider: AgentProvider = url == claude ? .claude : .codex
            if provider == .codex { try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
            let target = url.appendingPathExtension("original")
            try Data("{}".utf8).write(to: target)
            try fm.createSymbolicLink(at: url, withDestinationURL: target)
            installer.install(provider)
            check(installer.state(provider) == .unmanaged && installer.lastError != nil &&
                  !fm.fileExists(atPath: script.path), "linked settings marked unmanaged before writes")
            installer.uninstall(provider)
            let contents = try Data(contentsOf: target)
            check(installer.lastError != nil && contents == Data("{}".utf8) &&
                  (try? fm.destinationOfSymbolicLink(atPath: url.path)) == target.path, "uninstall preserves config link")
            try fm.removeItem(at: target)
            installer.install(provider)
            check(installer.lastError != nil && !fm.fileExists(atPath: script.path), "dangling link protected")
            try fm.removeItem(at: url)
        }
        let fixture = #"{"meta" : {"text":"escaped \"hooks\"","hooks":false}, "hooks":{},"theme":  "dark"}"#
        try Data(fixture.utf8).write(to: claude)
        installer.install(.claude)
        let formatted = try String(contentsOf: claude, encoding: .utf8)
        check(formatted.hasPrefix(String(fixture.prefix(while: { $0 != "}" }))) &&
              formatted.hasSuffix(#","theme":  "dark"}"#), "preserve unrelated JSON bytes and nested keys")
        let count = installer.backups.count
        installer.install(.claude)
        check(installer.lastError == nil && installer.backups.count == count, "idempotent reinstall avoids backup")
        installer.install(.codex)
        func mode(_ path: String) -> Int? {
            (try? fm.attributesOfItem(atPath: path)[.posixPermissions]) as? Int
        }
        check(mode(script.path) == 0o700 && mode(claude.path) == 0o600 && mode(codex.path) == 0o600,
              "hook 0700, configs 0600")

        let realSettings = claude.appendingPathExtension("linked")
        try fm.moveItem(at: claude, to: realSettings)
        try fm.createSymbolicLink(at: claude, withDestinationURL: realSettings)
        let saved = try Data(contentsOf: realSettings)
        installer.uninstall(.claude)
        check(installer.lastError != nil, "unmanaged provider blocks only itself")
        installer.uninstall(.codex)
        check(installer.lastError == nil && installer.codexState == .notInstalled &&
              fm.fileExists(atPath: script.path), "remove Codex without breaking linked Claude")
        installer.install(.codex)
        check(installer.codexState == .installed, "Codex install independent of linked Claude")
        let after = try Data(contentsOf: realSettings)
        check(installer.claudeState == .unmanaged && saved == after && fm.fileExists(atPath: script.path),
              "linked existing installation remains intact with manual removal status")
        try fm.removeItem(at: claude)
        try fm.moveItem(at: realSettings, to: claude)
        installer.refreshStatus()
        check(installer.claudeState == .installed && installer.codexState == .installed, "normal settings manageable after link removed")

        let savedCodex = try Data(contentsOf: codex)
        for _ in 0..<3 {
            installer.uninstall(.claude)
            check(installer.lastError == nil && installer.codexState == .installed, "keep shared script while Codex active")
            installer.install(.claude)
        }
        let backups = installer.backups.filter { $0.provider == .claude }
        check(backups.count == 3 && mode(AgentHookInstaller.backupDirectory.path) == 0o700 &&
              backups.allSatisfy { mode($0.url.path) == 0o600 }, "retain only three protected provider snapshots")
        guard let first = backups.first else { exit(1) }
        let original = try Data(contentsOf: first.url)
        installer.restore(first)
        let restored = try Data(contentsOf: claude)
        let untouched = try Data(contentsOf: codex)
        check(installer.lastError == nil && restored == original && savedCodex == untouched, "restore one provider exactly")
        installer.install(.claude)
        let bad = Data(#"{"hooks":{},"h\u006foks":{}}"#.utf8)
        let valid = try Data(contentsOf: codex)
        try bad.write(to: codex)
        installer.install(.codex)
        check(installer.lastError != nil && (try? Data(contentsOf: codex)) == bad, "ambiguous hooks rejected without rewrite")
        try valid.write(to: codex)
        installer.refreshStatus()

        let folder = TranscriptFile.root(.claude) + "/safe"
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let log = folder + "/check.jsonl"
        fm.createFile(atPath: log, contents: Data("initial".utf8))
        let external = root + "/outside.jsonl"
        fm.createFile(atPath: external, contents: Data())
        try fm.createSymbolicLink(atPath: folder + "/link.jsonl", withDestinationPath: external)
        try fm.createSymbolicLink(atPath: folder + "/sub", withDestinationPath: root)
        check(TranscriptFile.reader(log, provider: .claude) != nil &&
              TranscriptFile.reader(log, provider: .codex) == nil, "provider roots separated")
        for invalid in [external, folder + "/../../../outside.jsonl", log + "\0.jsonl", folder + "/link.jsonl",
                        folder + "/sub/outside.jsonl", folder + "/invalid.txt", folder + "/./check.jsonl"] {
            check(TranscriptFile.reader(invalid, provider: .claude) == nil, "reject unsafe transcript")
        }
        let codexRoot = TranscriptFile.root(.codex)
        try fm.createDirectory(atPath: codexRoot, withIntermediateDirectories: true)
        let rollout = codexRoot + "/test.jsonl"
        fm.createFile(atPath: rollout, contents: Data())
        check(TranscriptFile.reader(rollout, provider: .codex) != nil, "allow Codex rollout under CODEX_HOME")
        let held = TranscriptFile.reader(log, provider: .claude)!
        try fm.moveItem(atPath: log, toPath: log + ".old")
        try Data("outside".utf8).write(to: URL(fileURLWithPath: external))
        try fm.createSymbolicLink(atPath: log, withDestinationPath: external)
        let originalBytes = try held.read(upToCount: 7)
        check(originalBytes == Data("initial".utf8) && TranscriptFile.reader(log, provider: .claude) == nil,
              "open transcript descriptor does not follow replacement")
        try held.close()
        var lines = TranscriptLines()
        var records: [Data] = []
        for _ in 0..<17 {
            lines.append(Data(repeating: 65, count: 65536)) { records.append($0) }
        }
        lines.append(Data("ignored\nvalid".utf8)) { records.append($0) }
        lines.append(Data("!\n".utf8)) { records.append($0) }
        check(records == [Data("valid!".utf8)], "drop oversized line, resume at newline")

        try await terminalAndSocketTests(root: root)
        try await artworkChecks()
    }

    static func transcriptLocations(root: String) throws {
        let fm = FileManager.default
        let home = root + "/gui-home"
        try fm.createDirectory(atPath: home, withIntermediateDirectories: true)
        for provider in AgentProvider.allCases {
            let link = home + (provider == .claude ? "/.claude" : "/.codex")
            let folder = provider == .claude ? "/projects" : "/sessions"
            let target = link + "-storage"
            let child = provider == .claude ? "/demo/session/subagents" : "/2026/12/17"
            let suffix = folder + child + "/event.jsonl"
            try fm.createDirectory(atPath: target + folder + child, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: URL(fileURLWithPath: target + suffix))
            try fm.createSymbolicLink(atPath: link, withDestinationPath: target)
            let location = TranscriptFile.Location(provider, homeDirectory: home, environment: [:])
            check(location.reader(link + suffix) != nil && location.reader(target + suffix) != nil,
                  "GUI default home with linked config, logical and physical paths")
            try fm.createSymbolicLink(atPath: target + folder + "/redirect", withDestinationPath: target + folder + child)
            check(location.reader(link + folder + "/redirect/event.jsonl") == nil,
                  "reject intermediate links within trusted transcript root")
            let other = target + "-new"
            try fm.createDirectory(atPath: other + folder + child, withIntermediateDirectories: true)
            try Data("other".utf8).write(to: URL(fileURLWithPath: other + suffix))
            try fm.removeItem(atPath: link)
            try fm.createSymbolicLink(atPath: link, withDestinationPath: other)
            let original = try location.reader(link + suffix)?.read(upToCount: 8)
            check(original == Data("{}".utf8) && location.reader(other + suffix) == nil,
                  "retargeted home does not expand trust")
            let env = [(provider == .claude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME"): other]
            let custom = TranscriptFile.Location(provider, homeDirectory: home, environment: env)
            check(custom.reader(other + suffix) != nil && custom.reader(target + suffix) == nil,
                  "explicit custom home only")
        }
    }

    static func terminalAndSocketTests(root: String) async throws {
        let server = AgentSocketServer()
        let suite = "dallang.tests." + URL(fileURLWithPath: root).lastPathComponent
        let defaults = UserDefaults(suiteName: suite)!
        defer { server.stop(); defaults.removePersistentDomain(forName: suite) }
        check(server.start(), "start isolated socket")
        check(TerminalNotify.install() && !TerminalNotify.needsUpdate, "install private shell hook")
        let id = defaults.string(forKey: TerminalNotify.installKey)!
        var accepted = 0, leaked = 0
        server.onTerminalCompletion = { incoming, status, seconds in
            if incoming == id && status == 7 && (60...65).contains(seconds) { accepted += 1 }
            if incoming == id && status == 5 { leaked += 1 }
        }
        let hook = try String(contentsOf: TerminalNotify.zshrcURL, encoding: .utf8)
        check(!hook.contains("dallang://") && !hook.contains(id), "shell hook has no URL or persistent ID")
        guard hook.contains(suite) else { exit(2) }
        let stale = hook.replacingOccurrences(of: suite, with: "old.bundle")
        try stale.write(to: TerminalNotify.zshrcURL, atomically: true, encoding: .utf8)
        check(TerminalNotify.needsUpdate, "bundle change requires shell hook update")
        try hook.write(to: TerminalNotify.zshrcURL, atomically: true, encoding: .utf8)
        defaults.synchronize()
        let zsh = Process()
        zsh.executableURL = URL(fileURLWithPath: "/bin/zsh")
        zsh.arguments = ["-dfi"]
        zsh.environment = ["HOME": root, "ZDOTDIR": root, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        zsh.currentDirectoryURL = URL(fileURLWithPath: root)
        let input = Pipe()
        zsh.standardInput = input
        zsh.standardError = FileHandle.nullDevice
        zsh.standardOutput = FileHandle.nullDevice
        try zsh.run()
        let commands = """
        autoload -Uz add-zsh-hook
        first_hook() { return 0 }
        add-zsh-hook precmd first_hook
        source "$HOME/.zshrc"
        simulate_elapsed() { __dallang_start=$(( EPOCHSECONDS - 60 )) }
        add-zsh-hook preexec simulate_elapsed
        claude() { return 5 }
        claude
        ( exit 7 )
        exit 0

        """
        try input.fileHandleForWriting.write(contentsOf: Data(commands.utf8))
        try input.fileHandleForWriting.close()
        zsh.waitUntilExit()
        for _ in 0..<40 where accepted == 0 { try await Task.sleep(for: .milliseconds(50)) }
        check(zsh.terminationStatus == 0 && accepted == 1, "interactive zsh chain preserves status 7 via defaults and socket")
        try await Task.sleep(for: .milliseconds(300))
        check(leaked == 0, "interactive tool typed as a single word is excluded")
        check(!TerminalNotify.shouldNotify(id: UUID().uuidString, seconds: 60, now: 1) &&
              !TerminalNotify.shouldNotify(id: id, seconds: 12, now: 1) &&
              TerminalNotify.shouldNotify(id: id, seconds: 60, now: 1) &&
              !TerminalNotify.shouldNotify(id: id, seconds: 60, now: 2), "install ID, minimum duration and rate checks")
        check(TerminalNotify.uninstall() && !TerminalNotify.shouldNotify(id: id, seconds: 60, now: 5), "reject after uninstall")
        let saved = try FileManager.default.contentsOfDirectory(at: AgentHookInstaller.backupDirectory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("zshrc-") }
        let home = try FileManager.default.contentsOfDirectory(atPath: root)
        let copy = try saved.first.map { try String(contentsOf: $0, encoding: .utf8) }
        let access = try saved.first.flatMap { try FileManager.default.attributesOfItem(atPath: $0.path)[.posixPermissions] as? Int }
        check(saved.count == 1 && access == 0o600 && copy == hook &&
              !home.contains { $0.hasPrefix(".zshrc.") }, "shell file backup stays private")
        var hooked: AgentHookEnvelope?
        server.onEnvelope = { hooked = $0 }
        let agentHook = Process(), agentInput = Pipe()
        let hookFile = root + "/hook-under-test.sh"
        try AgentHookScript.text.write(toFile: hookFile, atomically: true, encoding: .utf8)
        agentHook.executableURL = URL(fileURLWithPath: "/bin/bash")
        agentHook.arguments = [hookFile, "codex"]
        agentHook.environment = ["HOME": root, "PATH": "/usr/bin:/bin", "PERL5OPT": "-Mmissing"]
        agentHook.standardInput = agentInput
        try agentHook.run()
        try agentInput.fileHandleForWriting.write(contentsOf: Data(#"""
        {"prompt": "{\"session_id\": \"wrong\"}", "tool_response": {"session_id": "wrong", "x": ["}", 1]},
         "hook_event_name": "PostToolBatch", "session_id": "s-1", "cwd": "/tmp/한글 \"폴더\"", "tool_name": "Read",
         "tool_calls": [{"tool_use_id": "a", "input": {"tool_use_id": "no"}}, {"other": 1}, {"tool_use_id": "b"}]}
        """#.utf8))
        try agentInput.fileHandleForWriting.close()
        agentHook.waitUntilExit()
        for _ in 0..<40 where hooked == nil { try await Task.sleep(for: .milliseconds(50)) }
        check(agentHook.terminationStatus == 0 && hooked?.sessionId == "s-1" && hooked?.event == "PostToolBatch" && hooked?.provider == .codex &&
              hooked?.cwd == "/tmp/한글 \"폴더\"" && hooked?.tool == nil && hooked?.batch == ["a", "b"],
              "agent hook works with macOS's own tools, sends no text")
        var events = 0
        server.onEnvelope = { _ in events += 1 }
        let test = Process()
        test.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        test.arguments = ["-c", """
        import socket,sys,time
        def connect():
            s=socket.socket(socket.AF_UNIX)
            s.settimeout(1)
            s.connect(sys.argv[1])
            return s
        held=[]
        for i in range(int(sys.argv[2])):
            held.append(connect())
            time.sleep(.005)
        with connect() as extra:
            assert extra.recv(1)==b''
        for s in held:
            s.sendall(b'{"provider":"claude","event":"Stop","session_id":"fixture"}\\n')
            s.close()
        time.sleep(.2)
        with connect() as s:
            s.sendall(b'{"provider":"claude","event":"Stop","session_id":"fixture"}\\n')
            assert s.recv(1)==b''
        """, AgentSocketServer.socketPath, String(AgentSocketServer.connectionLimit)]
        try test.run()
        test.waitUntilExit()
        try await Task.sleep(for: .milliseconds(150))
        check(test.terminationStatus == 0 && events == AgentSocketServer.connectionLimit + 1, "socket capacity and recovery")
    }

    static func artworkChecks() async throws {
        check(ArtworkDownload.allowed(URL(string: "https://i.scdn.co/image/123")!) &&
              !ArtworkDownload.allowed(URL(string: "https://i.scdn.co.invalid/")!) &&
              !ArtworkDownload.allowed(URL(string: "http://i.scdn.co/")!) &&
              !ArtworkDownload.allowed(URL(string: "https://i.ytimg.com/vi/x/hqdefault.jpg")!) &&
              !ArtworkDownload.allowed(URL(string: "https://i.scdn.co:8443/")!), "Spotify allowlist")
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let url = URL(string: "https://i.scdn.co/image/test")!
        var retry = SpotifyArtworkRetry()
        retry.failed(url, now: 100)
        check(!retry.allows(url, now: 129) && retry.allows(url, now: 130) &&
              retry.allows(URL(string: "https://i.scdn.co/image/new")!, now: 101), "Spotify retry delay per failed cover")
        let task = session.dataTask(with: url) // Never resumed. Simulate delegate inputs only.
        let redirection = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)!
        let delegate = ArtworkDownload()
        var next: URLRequest?
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: redirection,
                            newRequest: URLRequest(url: URL(string: "https://example.invalid/image")!)) { next = $0 }
        check(next == nil, "reject redirect to non-artwork host")
        for size in [10_485_760, 10_485_761] {
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Length": String(size)])!
            var allowed = false
            delegate.urlSession(session, dataTask: task, didReceive: response) { allowed = $0 == .allow }
            check(allowed == (size <= 10_485_760), "download limit at \(size) bytes")
        }
        let streaming = ArtworkDownload()
        let block = Data(repeating: 0, count: 1_048_576)
        for _ in 0..<10 { streaming.urlSession(session, dataTask: task, didReceive: block) }
        check(task.state == .suspended, "streaming at limit")
        streaming.urlSession(session, dataTask: task, didReceive: Data([0]))
        check(task.state == .canceling || task.state == .completed, "streaming cancels above limit")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        let png = rep.representation(using: .png, properties: [:])!
        check(ArtworkDownload.thumbnail(png) != nil, "decode valid cover")
        let invalid = await ArtworkDownload.fetch(URL(string: "file:///no-access")!)
        check(invalid == nil && ArtworkDownload.thumbnail(Data([1, 2, 3])) == nil, "invalid cover rejected")
    }
}
