import AppKit
import Combine

@main @MainActor
enum Regression {
    static func check(_ ok: Bool, _ message: String) {
        print(ok ? "PASS" : "FAIL", message)
        fflush(stdout)
        if !ok { exit(1) }
    }

    static func layoutChecks() {
        check(NotchWidth.minimum(2) == 700, "two providers reserve four reset captions and gear")
        check(NotchWidth.minimum(1) == 520, "single provider minimum")
        check(NotchWidth.minimum(0) == 520, "no provider minimum")
        UserDefaults.standard.set(true, forKey: QuickActions.enabledKey)
        check(NotchWidth.minimum(2) == 730 && NotchWidth.minimum(1) == 520, "room for the lock button beside the gear")
        UserDefaults.standard.removeObject(forKey: QuickActions.enabledKey)
        let bounds = CGRect(x: -900, y: 400, width: 700, height: 270)
        for open in [true, false] {
            func receives(_ x: CGFloat, _ y: CGFloat) -> Bool {
                NotchViewModel.acceptsPointer(CGPoint(x: x, y: y), in: bounds, open: open)
            }
            check(!receives(-903, 500) && !receives(-197, 500) && !receives(-500, 397),
                  "transparent margins pass through, open=\(open)")
            check(!receives(-899, 401) && !receives(-201, 401) && receives(-500, 401)
                  && receives(-899, 669), "only rounded corners pass through, open=\(open)")
        }
        let rejected = SettingsStore.LoginState(.notRegistered, requested: true)
        let retained = SettingsStore.LoginState(.enabled, requested: false)
        let approval = SettingsStore.LoginState(.requiresApproval, requested: true)
        check(!rejected.enabled && rejected.note != nil && retained.enabled && retained.note != nil,
              "failed login changes keep actual registration state")
        check(!approval.enabled && approval.note != nil && approval.note != rejected.note,
              "login approval has a separate explanation")
        check(SettingsStore.LoginState(.enabled, requested: true).note == nil
              && SettingsStore.LoginState(.notRegistered, requested: false).note == nil,
              "successful login changes show no warning")
        let suite = "dallang.layout." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let widthKey = "appearance.openWidth"
        prefs.set(540, forKey: widthKey)
        let saved = prefs.double(forKey: widthKey)
        check(NotchWidth.visible(saved, providers: 2, screen: 1440) == 700 &&
              NotchWidth.visible(saved, providers: 1, screen: 1440) == 540 &&
              prefs.double(forKey: widthKey) == 540, "only display is clamped")
        for screenWidth: CGFloat in [600, 1440] {
            let screen = CGSize(width: screenWidth, height: 900)
            for width: CGFloat in [520, 1200, 760] {
                let visible = NotchWidth.visible(width, providers: 2, screen: screenWidth)
                let panel = NotchWidth.panelSize(screen: screen, maxHeight: 810, padding: 60)
                check(panel.width == min(1320, screenWidth) && panel.height == 870 &&
                      visible == min(screenWidth, max(width, 700)) && visible <= panel.width,
                      "fixed panel across drag and reset \(screenWidth) / \(width)")
            }
        }

        let cpu = NotchInfoItem.cpuKey, memory = NotchInfoItem.memoryKey
        let legacy = NotchInfoItem.systemKey
        NotchInfoItem.migrate(prefs)
        check(!prefs.bool(forKey: cpu) && !prefs.bool(forKey: memory), "missing system preference")
        for value in [false, true] {
            NotchInfoItem.resetSystem(prefs)
            prefs.set(value, forKey: legacy)
            NotchInfoItem.migrate(prefs)
            check(prefs.object(forKey: cpu) as? Bool == value && prefs.object(forKey: memory) as? Bool == value
                  && prefs.object(forKey: legacy) == nil, "migrate system preference \(value)")
        }
        prefs.set(false, forKey: cpu)
        NotchInfoItem.migrate(prefs)
        check(!prefs.bool(forKey: cpu) && prefs.bool(forKey: memory), "independent switch after restart")
        prefs.set(true, forKey: legacy)
        NotchInfoItem.resetSystem(prefs)
        NotchInfoItem.migrate(prefs)
        check([cpu, memory, legacy].allSatisfy { prefs.object(forKey: $0) == nil }, "reset removes legacy state")

        let area = CGRect(x: 18, y: 36, width: 484, height: 220)
        let size = CGSize(width: 250, height: 60)
        for anchor in [CGRect(x: 0, y: 40, width: 30, height: 20),
                       CGRect(x: 480, y: 225, width: 30, height: 20)] {
            let origin = HintLayout.origin(anchor: anchor, size: size, area: area)
            let box = CGRect(origin: origin, size: size)
            check(area.contains(box) && (anchor.minY < 100 ? box.minY > anchor.maxY : box.maxY < anchor.minY),
                  "hint stays inside and flips near bottom \(anchor.minY)")
        }
    }

    static func hintChecks() async throws {
        final class Target: HintTrackingView {
            override var hoveredRect: CGRect? { CGRect(x: 10, y: 20, width: 30, height: 40) }
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let button = HintTrackingView(frame: CGRect(x: 40, y: 50, width: 60, height: 20))
        window.contentView?.addSubview(button)
        check(button.clipsToBounds && button.bounds.contains(button.visibleRect),
              "a hint reacts only over its own control, not the whole notch")
        let hints = NotchHints()
        let view = Target(frame: .zero)
        view.configure(nil, text: "pause")
        view.hoverChanged(true)
        view.configure(hints, text: "pause")
        try await Task.sleep(for: .milliseconds(100))
        check(hints.item == nil, "restored hover still waits before showing a hint")
        view.configure(hints, text: "play")
        for _ in 0..<30 where hints.item == nil { try await Task.sleep(for: .milliseconds(50)) }
        check(hints.item?.text == "play", "card dismissal resumes hover with latest text")
        view.configure(hints, text: "pause")
        try await Task.sleep(for: .milliseconds(50))
        check(hints.item?.text == "pause", "visible hint follows playback without pointer motion")
        view.hoverChanged(false)
        check(hints.item == nil, "leaving the restored control dismisses immediately")
    }

    static func main() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["DALLANG_FIXTURE"], root.hasPrefix("/private/tmp/"),
              env["CLAUDE_CONFIG_DIR"] == root + "/.claude" else { exit(2) }
        try FileManager.default.createDirectory(atPath: root + "/linked-home", withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(atPath: root + "/.claude", withDestinationPath: root + "/linked-home")
        guard
              AgentHookInstaller.scriptURL.path.hasPrefix(root + "/"),
              AgentHookInstaller.claudeSettingsURL.path.hasPrefix(root + "/"),
              AgentHookInstaller.codexHooksURL.path.hasPrefix(root + "/") else { exit(2) }
        layoutChecks()
        try await hintChecks()
        try await securityChecks(root: root)
        let installer = AgentHookInstaller.shared
        installer.install(.claude)
        installer.install(.codex)
        check(installer.claudeState == .installed && installer.codexState == .installed, "isolated v2 install")
        try "/tmp/dallang.sock".write(to: AgentHookInstaller.scriptURL, atomically: true, encoding: .utf8)
        installer.refreshStatus()
        check(installer.claudeState == .partial, "legacy mismatched hook visible")
        installer.install(.claude)
        check(installer.lastError != nil && (try? String(contentsOf: AgentHookInstaller.scriptURL, encoding: .utf8)) == "/tmp/dallang.sock",
              "custom hook script remains untouched")
        try Data(AgentHookScript.text.utf8).write(to: AgentHookInstaller.scriptURL)
        let config = AgentHookInstaller.claudeSettingsURL
        var oldConfig = try JSONSerialization.jsonObject(with: Data(contentsOf:config)) as! [String:Any]
        var hooks = oldConfig["hooks"] as! [String:Any]
        hooks["Interrupt"] = hooks["Stop"]
        oldConfig["hooks"] = hooks
        try JSONSerialization.data(withJSONObject:oldConfig).write(to:config)
        installer.install(.claude)
        let migrated = try JSONSerialization.jsonObject(with: Data(contentsOf:config)) as! [String:Any]
        check((migrated["hooks"] as! [String:Any])["Interrupt"] == nil && installer.claudeState == .installed,"obsolete Interrupt removed on reinstall")
        let store = AgentSessionStore.shared
        let usage = AgentUsageManager.shared
        let now = Date()
        func event(_ type: String, _ worker: String = "main", _ session: String = "s", pid: pid_t? = nil, path: String? = nil) -> AgentHookEnvelope {
            var json: [String:Any] = ["session_id":session,"provider":"claude","event":type,"agent_id":worker,"tool_use_id":"t","interactive":false]
            if let pid { json["claude_process_id"] = Int(pid) }
            if let path { json["transcript_path"] = path }
            return AgentHookEnvelope(json: json)!
        }
        let suite = "dallang.regression." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let testUsage = AgentUsageManager(defaults: defaults)
        check(testUsage.enabledProviders == [.claude, .codex], "both providers enabled by default")
        testUsage.finished(.claude)
        testUsage.setEnabled(false, for: .claude)
        testUsage.refresh(force: true)
        testUsage.retry(.claude)
        testUsage.finished(.claude)
        check(testUsage.enabledProviders == [.codex] && testUsage.completionTasks[.claude] == nil &&
              testUsage.lastAttempt[.claude] == nil && testUsage.lastAttempt[.codex] != nil, "opt-out blocks manual, completion and retry only for Claude")
        testUsage.setEnabled(false, for: .codex)
        testUsage.refreshIfNeeded()
        check(testUsage.lastAttempt.isEmpty && AgentUsageManager(defaults: defaults).enabledProviders.isEmpty, "both disabled persists and blocks refresh")
        testUsage.setEnabled(true, for: .codex)
        check(testUsage.lastAttempt[.codex] != nil && testUsage.lastAttempt[.claude] == nil, "re-enable only Codex refresh")
        check(AgentUsageManager(defaults: defaults).enabledProviders == [.codex], "Codex-only selection persists")
        testUsage.setEnabled(false, for: .codex)
        let deadline = Date().addingTimeInterval(0.35)
        testUsage.backoffUntil[.codex] = deadline
        testUsage.rateLimited.insert(.codex)
        testUsage.setEnabled(true, for: .codex)
        testUsage.setEnabled(false, for: .codex)
        testUsage.setEnabled(true, for: .codex)
        check(testUsage.lastAttempt[.codex] == nil && testUsage.rateLimitedUntil(.codex) == deadline
              && testUsage.codexStatus.isError, "re-enable preserves the original quota deadline")
        for _ in 0..<40 where testUsage.lastAttempt[.codex] == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        check((testUsage.lastAttempt[.codex] ?? .distantPast) >= deadline,
              "re-enable restores automatic retry after rate limit")
        testUsage.setEnabled(false, for: .codex)
        let quotaAlerts = NotchAlertCoordinator.shared
        let testPanel = ObjectIdentifier(testUsage)
        quotaAlerts.setClosed(testPanel, true)
        quotaAlerts.show(NotchAlert(style: .symbol("gauge"), title: "old", detail: nil, quota: .claude), duration: 20)
        quotaAlerts.show(NotchAlert(style: .symbol("gauge"), title: "change", detail: nil, usageChange: .claude), duration: 20)
        quotaAlerts.show(NotchAlert(style: .symbol("gauge"), title: "other", detail: nil, quota: .codex), duration: 20)
        quotaAlerts.dismissUsage(.claude)
        check(quotaAlerts.current?.title == "other", "dismiss only disabled provider alerts")
        quotaAlerts.dismissUsage(.codex)
        check(quotaAlerts.current == nil, "no stale usage alerts survive")
        quotaAlerts.setClosed(testPanel, false)
        store.ingest(event("UserPromptSubmit", "main", "warning-test", path: root + "/denied.jsonl"))
        check(store.transcriptWarnings.contains(.claude), "untrusted path sets warning")
        let validPath = TranscriptFile.root(.claude) + "/safe/ok.jsonl"
        try Data().write(to: URL(fileURLWithPath: validPath))
        store.ingest(event("UserPromptSubmit", "main", "warning-test", path: validPath))
        try await Task.sleep(for: .milliseconds(220))
        check(!store.transcriptWarnings.contains(.claude), "successful tailer attachment clears warning")
        store.ingest(event("SessionEnd", "main", "warning-test"))
        var activity = AgentActivityEvaluator()
        _ = activity.accept(event("PreToolUse"), now: now)
        activity.checkTools(at: now.addingTimeInterval(599)) { fatalError() }
        let child = Process()
        child.executableURL = URL(fileURLWithPath:"/bin/sleep")
        child.arguments = ["15"]
        try child.run()
        check(AgentProcessProbe.hasChildren(getpid()) == true && AgentProcessProbe.hasChildren(child.processIdentifier) == false, "real macOS child detection")
        activity.checkTools(at: now.addingTimeInterval(1800)) { AgentProcessProbe.hasChildren(getpid()) }
        check(activity.state(at: now.addingTimeInterval(1800)).isBusy, "01 simulated 30-minute tool")
        activity.checkTools(at: now.addingTimeInterval(1801)) { AgentProcessProbe.hasChildren(child.processIdentifier) }
        check(activity.stalled && activity.state(at: now.addingTimeInterval(1801)).needsAttention, "missing PostToolUse and Stop")
        _ = activity.accept(event("PostToolUse"))
        check(activity.state(at: Date()).isBusy && !activity.stalled, "late tool result resumes work")
        _ = activity.accept(event("Stop"))
        check(!activity.state(at: Date()).isBusy && child.isRunning, "02 surviving background process")
        let key = AgentSession.key(provider:.claude, sessionId:"expiry")
        store.ingest(event("PreToolUse","main","expiry",pid:child.processIdentifier))
        let revision = store.sessions[key]!.revision
        store.pollLiveness(at:Date().addingTimeInterval(601))
        check(store.sessions[key]?.revision == revision + 1 && store.needsReview(.claude) && usage.completionTasks[.claude] != nil, "expiry revision and completion refresh")
        store.ingest(event("SessionEnd","main","expiry"))
        child.terminate()
        child.waitUntilExit()
        try await additional(store, usage)
        let dir = root + "/.claude/projects/fixture"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let transcript = dir + "/s.jsonl"
        FileManager.default.createFile(atPath: transcript, contents: Data())
        store.ingest(event("UserPromptSubmit",path:transcript))
        store.ingest(event("PreToolUse"))
        store.ingest(event("PermissionRequest"))
        check(store.needsReview(.claude) && !store.isWorking(.claude), "permission prompt")
        store.ingest(event("SubagentStart","a"))
        store.ingest(event("SubagentStart","b"))
        store.ingest(event("SubagentStop","a"))
        check(store.isWorking(.claude), "03 + 04 sibling and approval")
        store.ingest(event("PostToolUse"))
        store.ingest(event("SubagentStop","b"))
        check(store.isWorking(.claude) && !store.needsReview(.claude), "approval resumed")
        for type in ["StopFailure","Interrupt"] {
            store.ingest(event("PreToolUse","c"+type))
            store.ingest(event(type))
            store.ingest(event("PostToolUse","c"+type))
            check(!store.isWorking(.claude), "05 " + type + " clears workers")
            store.ingest(event("UserPromptSubmit"))
        }
        store.ingest(event("PreToolUse","d"))
        try await Task.sleep(for:.milliseconds(450))
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath:transcript))
        try file.write(contentsOf:Data("{\"type\":\"user\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"[Request interrupted by user]\"}]}}\n".utf8))
        try file.close()
        try await Task.sleep(for:.milliseconds(700))
        check(!store.isWorking(.claude), "05 filesystem Esc transcript")
        let proc = Process()
        let offline = env["DALLANG_OFFLINE_TEST"] == "1"
        proc.executableURL = URL(fileURLWithPath: offline ? "/bin/sleep" : NSHomeDirectory()+"/.local/bin/claude")
        proc.arguments = offline ? ["20"] : ["doctor"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        try await Task.sleep(for:.milliseconds(120))
        guard proc.isRunning else { exit(3) }
        store.ingest(event("UserPromptSubmit","main","pid",pid:proc.processIdentifier))
        let priorDeliveryCount = AgentNotifier.shared.deliveries.count
        store.startLivenessTimer()
        let start = Date()
        guard proc.isRunning, kill(proc.processIdentifier, SIGKILL) == 0 else { exit(4) }
        proc.waitUntilExit()
        while store.isWorking(.claude) && -start.timeIntervalSinceNow < 4.1 { try await Task.sleep(for:.milliseconds(40)) }
        check(store.sessions.values.contains { $0.sessionId == "pid" && $0.state == .ended } && -start.timeIntervalSinceNow < 4, "06 isolated child SIGKILL \(-start.timeIntervalSinceNow)s")
        check(AgentNotifier.shared.deliveries.count == priorDeliveryCount, "no false process completion")
        let old = root+"/.claude/projects/test"
        try FileManager.default.createDirectory(atPath:old,withIntermediateDirectories:true)
        try "{\"cwd\":\"/fixture\",\"type\":\"user\",\"message\":{\"content\":\"dummy\"}}\n".write(toFile:old+"/00000000-0000-4000-8000-000000000001.jsonl",atomically:true,encoding:.utf8)
        let items = AgentSessionDiscovery.discoverClaude(cutoff:.distantPast).filter { $0.provider == .claude }
        check(!items.isEmpty && !items.contains { $0.state.isBusy }, "07 startup discovery")
        store.ingest(event("UserPromptSubmit","main","wake"))
        let wake = Date()
        usage.networkChanged(unavailable:true)
        usage.networkFailures.insert(.claude)
        usage.backoffUntil[.claude] = Date().addingTimeInterval(30)
        usage.networkChanged(unavailable:false)
        usage.resumeAfterWake()
        try await Task.sleep(for:.seconds(3.8))
        let delay = usage.lastAttempt[.claude]?.timeIntervalSince(wake) ?? -1
        check(store.isWorking(.claude) && (3...5).contains(delay), "08 + 10 simulated wake/reconnect \(delay)s")
        store.ingest(event("Stop","main","wake"))
        check(!store.isWorking(.claude), "08 completion after wake")
        usage.rateLimited.insert(.claude)
        usage.backoffUntil[.claude] = Date().addingTimeInterval(300)
        usage.lastAttempt[.claude] = nil
        for _ in 0..<10 { usage.retry(.claude); usage.refresh(force:true) }
        check(usage.lastAttempt[.claude] == nil, "11 repeated manual refresh during 429")
        check(usage.valid([AgentUsageWindow(id:"five_hour",label:"5h",percent:0,resetsAt:.distantPast)],.claude) && usage.valid([], .claude), "expired reset timestamp vs missing primary")
        let alerts = NotchAlertCoordinator.shared
        let screens = (0..<3).map { _ in NSObject() }
        let ids = screens.map { ObjectIdentifier($0) }
        for id in ids { alerts.setClosed(id,true); alerts.start() }
        var shown: [UUID] = []
        let observer = alerts.$current.compactMap { $0 }.sink { shown.append($0.id) }
        BatteryMonitor.shared.events.send(.pluggedIn(percentage:40))
        BluetoothMonitor.shared.events.send(BluetoothEvent(deviceName:"Fixture", connected:false,deviceKind:.headphones,date:Date()))
        check(shown.count == 1, "12 single subscription battery")
        alerts.setOpen(ids[0],true)
        alerts.show(NotchAlert(style:.symbol("x"),title:"recovered",tint:.green,quota:.claude),duration:0.2)
        check(alerts.current == nil,"13 open display blocks other displays")
        alerts.hud = true
        alerts.setOpen(ids[0],false)
        check(alerts.current == nil, "13 HUD suppresses")
        for id in ids { alerts.setSuppressed(id,true) }
        alerts.hud = false
        alerts.setOpen(ids[0],false)
        check(alerts.current == nil,"fullscreen suppression")
        alerts.setSuppressed(ids[1],false)
        check(alerts.current?.title == "recovered","13 replay recovery")
        try await Task.sleep(for:.milliseconds(350))
        print("delivery counts",shown.count, Set(shown).count,alerts.current?.title ?? "-")
        check(shown.count == 3 && shown.first == shown.last, "13 replay same battery event")
        try await Task.sleep(for:.seconds(3.15))
        check(alerts.current?.title == "Fixture" && Set(shown).count == 3,"12 Bluetooth once")
        observer.cancel()
        let geometry = NotchGeometry(screenFrame:CGRect(x:0,y:0,width:1440,height:900),notchSize:CGSize(width:200,height:32),hasHardwareNotch:true)
        for size in [CGSize(width:1440,height:900), CGSize(width:900,height:1440)] {
            var frame = geometry
            frame.screenFrame.size = size
            let model = NotchViewModel(geometry:frame, settings:SettingsStore.shared)
            model.open()
            let rect = model.openNotchScreenRect
            let lower = CGPoint(x:rect.midX, y:rect.minY - 25)
            check(!rect.contains(lower) && rect.contains(CGPoint(x:rect.midX,y:rect.midY)), "17 outside click geometry " + String(Int(size.width)))
            model.close()
        }
        let resizing = NotchViewModel(geometry: geometry, settings: SettingsStore.shared)
        resizing.pointerLocation = { CGPoint(x: geometry.screenFrame.midX, y: 100) } // on the settings window
        resizing.preview(true)
        resizing.openNotchHoverChanged(false)
        try await Task.sleep(for: .milliseconds(400))
        check(resizing.state == .open, "stays open while its width is being changed")
        resizing.preview(false, hold: 0.3)
        try await Task.sleep(for: .milliseconds(100))
        check(resizing.state == .open, "a moment to look at the result")
        resizing.preview(true)
        try await Task.sleep(for: .milliseconds(400))
        check(resizing.state == .open, "changing it again keeps it open")
        resizing.preview(false, hold: 0.3)
        try await Task.sleep(for: .milliseconds(500))
        check(resizing.state == .closed, "closes after the preview")
        resizing.open()
        resizing.isPinned = true
        resizing.preview(true)
        resizing.preview(false, hold: 0.3)
        try await Task.sleep(for: .milliseconds(500))
        check(resizing.state == .open, "a pinned notch stays after the preview")
        resizing.close()

        let vm = NotchViewModel(geometry:geometry,settings:SettingsStore.shared)
        vm.open()
        vm.isPinned = true
        vm.openNotchHoverChanged(false)
        try await Task.sleep(for:.milliseconds(500))
        check(vm.state == .open, "18 pin")
        vm.close()
        try await Task.sleep(for:.milliseconds(100))
        check(vm.state == .closed && !vm.isPinned,"18 close")
        var pointer = CGPoint(x: geometry.screenFrame.midX, y: 500)
        vm.pointerLocation = { pointer }
        vm.open()
        vm.close()
        vm.openNotchHoverChanged(true)
        vm.openNotchHoverChanged(false)
        check(vm.state == .closed, "a click closes at once, hover can't call it off")
        vm.hoverChanged(true)
        try await Task.sleep(for:.milliseconds(100))
        check(vm.state == .closed, "the shrinking notch passing under the pointer doesn't reopen it")
        pointer.y = geometry.screenFrame.maxY - 5
        vm.hoverChanged(true)
        try await Task.sleep(for:.milliseconds(100))
        check(vm.state == .open || !SettingsStore.shared.openOnHover, "the pointer really on the notch opens it")
        vm.close()
        store.stop()
    }

    static func additional(_ store: AgentSessionStore, _ usage: AgentUsageManager) async throws {
        func send(_ event: String, _ worker: String = "main", _ tool: String = "x", _ kind: String = "Bash", _ notice: String? = nil) {
            var object = ["provider":"claude", "session_id":"review", "event":event, "agent_id":worker,"tool_use_id":tool,"tool":kind]
            object["notification_type"] = notice
            var input: [String:Any] = object
            if kind == "Task" { input["claude_process_id"] = Int(getpid()) }
            store.ingest(AgentHookEnvelope(json:input)!)
        }
        let key = AgentSession.key(provider:.claude,sessionId:"review")
        func approvals() -> Int { AgentNotifier.shared.deliveries.filter { $0.contains("승인 필요") }.count }
        send("UserPromptSubmit")
        send("PreToolUse","main","parent","Task")
        send("SubagentStart","sub")
        store.pollLiveness(at:Date().addingTimeInterval(901))
        check(store.sessions[key]?.processID == getpid() && AgentProcessProbe.hasShell(getpid()) == false &&
              store.isWorking(.claude) && !store.needsReview(.claude),"15 minute delegate")
        send("PermissionRequest","sub")
        send("Notification","main","x","Bash","permission_prompt")
        check(store.sessions[key]?.state == .permissionRequest && store.needsApproval(.claude) && !store.isWorking(.claude) && approvals()==1,"delegated approval once")
        send("PostToolUse","sub")
        send("StopFailure")
        send("UserPromptSubmit")
        send("PreToolUse")
        send("PreToolUse","main","y")
        send("PermissionRequest")
        check(store.needsApproval(.claude) && store.isWorking(.claude) && approvals()==2,"parallel approval once, still running")
        store.pollLiveness(at:Date().addingTimeInterval(10801))
        check(!store.needsApproval(.claude),"permission polling expires")
        send("UserPromptSubmit")
        let parser = AgentTranscriptParser(provider:.claude)
        let past = parser.parse(line:Data(#"{"type":"user","timestamp":"2026-01-01T00:00:00.000Z","message":{"content":"[Request interrupted by user]"}}"#.utf8))
        store.applyTranscriptEvents(past,to:key)
        check(past.count == 1 && store.isWorking(.claude),"late Esc ignored")
        send("Notification","main","x","Bash","elicitation_dialog")
        check(store.sessions[key]?.state == .waitingForInput,"elicitation waits")
        send("PreCompact"); send("PostCompact")
        check(!store.isWorking(.claude),"manual compact restored")
        send("SessionEnd")

        var peers = [Process]()
        for _ in 0..<2 {
            let proc = Process(), input = Pipe(), output = Pipe()
            proc.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
            proc.arguments = ["-u","-c","""
            import sys,json
            for line in sys.stdin:
                req=json.loads(line)
                if req['method']=='initialize':
                    print(json.dumps(dict(jsonrpc='2.0',id=req['id'],result=dict(protocolVersion=req['params']['protocolVersion'],capabilities={},serverInfo=dict(name='fixture',version='1')))))
            """]
            proc.standardInput=input
            proc.standardOutput=output
            try proc.run()
            let message = #"{"jsonrpc":"2.0","method":"initialize","id":1,"params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"fixture","version":"1"}}}"#
            input.fileHandleForWriting.write(Data((message+"\n").utf8))
            let ack = output.fileHandleForReading.availableData
            check(String(decoding:ack,as:UTF8.self).contains("serverInfo"), "stdio MCP initialize")
            input.fileHandleForWriting.write(Data("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n".utf8))
            peers.append(proc)
        }
        defer { for peer in peers where peer.isRunning { peer.terminate() } }
        let pid = getpid()
        store.ingest(AgentHookEnvelope(json:["session_id":"mcp","provider":"claude","event":"PreToolUse","tool_use_id":"x","claude_process_id":Int(pid),"interactive":false])!)
        store.pollLiveness(at: Date().addingTimeInterval(601))
        check(peers.allSatisfy { $0.isRunning } && store.needsReview(.claude) && !store.isWorking(.claude),"two stdio fixtures ignored after 601 seconds")
        store.ingest(AgentHookEnvelope(json:["session_id":"mcp","provider":"claude","event":"SessionEnd","interactive":false])!)
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath:"/bin/bash")
        shell.arguments = ["-c","read x; exit 0"]
        let pipe = Pipe()
        shell.standardInput = pipe
        try shell.run()
        try await Task.sleep(for:.milliseconds(120))
        check(AgentProcessProbe.hasShell(pid) == true,"active Bash recognized")
        pipe.fileHandleForWriting.closeFile()
        shell.waitUntilExit()

        let m = AgentUsageManager()
        m.rateLimited.insert(.claude)
        m.backoffUntil[.claude] = Date().addingTimeInterval(300)
        m.retry(.claude)
        check(m.rateLimitedUntil(.claude) != nil && m.lastAttempt[.claude] == nil,"429 blocks retry")
        m.received(.claude,code:401)
        m.backoffUntil[.claude]=Date().addingTimeInterval(1800)
        m.retry(.claude)
        check(m.rateLimitedUntil(.claude)==nil && m.lastAttempt[.claude] != nil,"429 to 401 allows retry")
        for code in [403,500,502] {
            m.rateLimited.insert(.codex)
            m.received(.codex,code:code)
            check(!m.rateLimited.contains(.codex),"429 cleared on HTTP \(code)")
        }
        m.rateLimited.insert(.codex)
        for seconds in [30,60,120,300,300] {
            m.networkError(.codex)
            check(m.rateLimitedUntil(.codex)==nil && abs(m.backoffUntil[.codex]!.timeIntervalSinceNow - Double(seconds))<1,"network delay \(seconds)")
        }
        check(AwakeTime.step(nil, 1) == 15 && AwakeTime.step(15, -1) == nil && AwakeTime.step(nil, -1) == nil &&
              AwakeTime.step(88, 1) == 105 && AwakeTime.step(720, 1) == 720 && AwakeTime.step(1000, -1) == 720,
              "keep-awake steps")
        check(AwakeTime.stops.allSatisfy { AwakeTime.minutes(at: AwakeTime.position($0)) == $0 } &&
              AwakeTime.minutes(at: 0) == nil, "keep-awake slider maps every stop")
        check(["90", "90분", "1:30", "1시간 30분", "1.5시간", "1시간 반", "1h30m"].allSatisfy { AwakeTime.parse($0) == .minutes(90) } &&
              AwakeTime.parse("계속") == .unlimited && AwakeTime.parse("9999") == .minutes(1440) &&
              ["", "0", "abc", "1:75", "-5", "시간"].allSatisfy { AwakeTime.parse($0) == nil }, "keep-awake typed times")
        func swipe(_ moves: [(Double, Double)]) -> SwipeTracker {
            var tracker = SwipeTracker()
            for move in moves { tracker.move(dx: move.0, dy: move.1) }
            return tracker
        }
        check(swipe(Array(repeating: (-9, 1), count: 40)).step == 1 && swipe(Array(repeating: (9, -1), count: 40)).step == -1 &&
              swipe(Array(repeating: (2, 9), count: 40)).step == 0 && swipe([(0, 12)] + Array(repeating: (-20, 0), count: 9)).step == 0 &&
              swipe([(-12, 0), (-10, 0)]).step == 0 && swipe([(-60, 0), (50, 0)]).step == 0,
              "settings swipe: one tab per gesture, never while scrolling, back in place when let go early")
        check(InstallLocation.isReadOnly(URL(fileURLWithPath: "/System/Library")), "read-only place noticed")
        check(!InstallLocation.isReadOnly(FileManager.default.temporaryDirectory), "ordinary folder left alone")
        check(PermissionItem.order([.mediaKeys, .weather, .calendar]) == [.calendar, .weather, .mediaKeys] &&
              PermissionItem.order([]).isEmpty && Set(PermissionItem.order(Set(PermissionItem.allCases))) == Set(PermissionItem.allCases),
              "permission screen asks for accessibility last")
        check(DownloadList.finalName("보고서.pdf.crdownload") == "보고서.pdf" && DownloadList.finalName("a.zip.download") == "a.zip" &&
              DownloadList.finalName("b.iso.part") == "b.iso" && DownloadList.finalName("c.zip") == nil &&
              DownloadList.finalName(".download") == nil, "names of files still being downloaded")
        let downloading = DownloadList.merge(partials: [.init(file: "a.zip.crdownload", size: 10), .init(file: "b.zip.part", size: 5)],
                                             reported: [.init(file: "a.zip", received: 25, total: 100)])
        check(downloading == [DownloadItem(name: "a.zip", received: 25, fraction: 0.25), DownloadItem(name: "b.zip", received: 5, fraction: nil)]
              && downloading[0].progressText == "25%", "one line per download, with the browser's own progress")
        let unnamed = [DownloadList.Partial(file: "Unconfirmed 1234.crdownload", size: 7)]
        check(DownloadList.merge(partials: unnamed, reported: [.init(file: "a.zip", received: 1, total: 0)]).map(\.name) == ["a.zip"] &&
              DownloadList.merge(partials: unnamed, reported: []).count == 1, "a download without its name yet isn't counted twice")

        check(SystemSensors.isChipSensor("PMU tdie3") && SystemSensors.isChipSensor("pACC MTR Temp Sensor5") &&
              !SystemSensors.isChipSensor("gas gauge battery") && !SystemSensors.isChipSensor("NAND CH0 temp") &&
              SystemSensors.average([50, 54, 0, -20, 400]) == 52 && SystemSensors.average([0]) == nil, "chip temperature")
        let speed = SystemSensors.speed(from: ["en0": .init(received: UInt32.max - 999, sent: 0), "en1": .init(received: 5_000, sent: 5_000)],
                                        to: ["en0": .init(received: 3_000, sent: 2_000), "en1": .init(received: 0, sent: 5_000),
                                             "en5": .init(received: 9_000, sent: 9_000)], seconds: 2)
        check(speed.down == 2_000 && speed.up == 1_000, "network speed across a counter wrap, restart and new connection")
        check(SystemSensors.speedText(400) == "0KB" && SystemSensors.speedText(81_200) == "81KB" &&
              SystemSensors.speedText(1_240_000) == "1.2MB" && SystemSensors.speedText(999_900) == "1.0MB" &&
              SystemSensors.speedText(112_000_000) == "112MB", "network speed text")

        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let icon = DockPreviewLayout.flipped(CGRect(x: 700, y: 912, width: 60, height: 60), screenHeight: 982)
        check(icon == CGRect(x: 700, y: 10, width: 60, height: 60), "Dock icon in AppKit's coordinates")
        check(DockPreviewLayout.edge(dock: CGRect(x: 300, y: 4, width: 900, height: 70), screen: display) == .bottom &&
              DockPreviewLayout.edge(dock: CGRect(x: 4, y: 100, width: 70, height: 700), screen: display) == .left &&
              DockPreviewLayout.edge(dock: CGRect(x: 1440, y: 100, width: 70, height: 700), screen: display) == .right, "Dock on each side")
        let above = DockPreviewLayout.frame(CGSize(width: 400, height: 180), icon: icon, edge: .bottom, screen: display)
        check(above == CGRect(x: 530, y: 78, width: 400, height: 180), "preview centred above its icon")
        let corner = CGRect(x: 20, y: 10, width: 60, height: 60)
        check(DockPreviewLayout.frame(CGSize(width: 400, height: 180), icon: corner, edge: .bottom, screen: display).minX == 8 &&
              display.contains(DockPreviewLayout.frame(CGSize(width: 400, height: 180), icon: CGRect(x: 1444, y: 900, width: 60, height: 60), edge: .right, screen: display)),
              "preview stays on the screen")
        check(DockPreviewLayout.keeps(CGPoint(x: 730, y: 74), panel: above, icon: icon, edge: .bottom) &&
              DockPreviewLayout.keeps(CGPoint(x: 560, y: 200), panel: above, icon: icon, edge: .bottom) &&
              !DockPreviewLayout.keeps(CGPoint(x: 560, y: 40), panel: above, icon: icon, edge: .bottom), "the way from the icon to the preview")
        check(DockPreviewLayout.rows([200, 200, 200], spacing: 10, limit: 420) == [[0, 1], [2]] &&
              DockPreviewLayout.rows([900], spacing: 10, limit: 420) == [[0]] && DockPreviewLayout.rows([], spacing: 10, limit: 420).isEmpty,
              "windows wrap to the next line")
        check(DockPreviewLayout.tile(CGSize(width: 3000, height: 500), height: 120).width == 210 &&
              DockPreviewLayout.tile(CGSize(width: 200, height: 900), height: 120).width == 114, "very wide and very tall windows")
        check(!PermissionItem.firstRun.contains(.screen) && !SettingsPane.groups(dock: false, switcher: true).joined().contains(.dock) &&
              !SettingsPane.groups(dock: true, switcher: false).joined().contains(.switcher) &&
              SettingsPane.groups(dock: true, switcher: true).joined().count == SettingsPane.allCases.count,
              "Dock and ⌘Tab settings only while they are on")

        var keys = SwitcherKeyState()
        func press(_ key: Int64, command: Bool = true, shift: Bool = false, other: Bool = false) -> (swallow: Bool, action: SwitcherKeyState.Action?) {
            keys.handle(.down, key: key, command: command, shift: shift, other: other)
        }
        check(press(48, command: false) == (false, nil) && press(12) == (false, nil) && press(48, other: true) == (false, nil) && !keys.isActive,
              "other keys pass through")
        check(press(48) == (true, .step(1)) && press(48, shift: true) == (true, .step(-1)) && press(13) == (true, nil) &&
              press(125) == (true, .row(down: true)), "keys while switching, ⌘W goes nowhere")
        check(keys.handle(.modifiers, key: 56, command: true, shift: true, other: false) == (false, nil) &&
              keys.handle(.modifiers, key: 55, command: false, shift: false, other: false) == (false, .finish) &&
              press(13) == (false, nil), "letting go of ⌘ chooses")
        _ = press(48)
        check(press(53) == (true, .cancel) && keys.handle(.modifiers, key: 55, command: false, shift: false, other: false) == (false, nil),
              "Esc chooses nothing")
        _ = press(48)
        check(press(12) == (true, .quit) && keys.isActive && press(12, shift: true) == (true, nil) &&
              keys.handle(.down, key: 12, command: true, shift: false, other: false, isRepeat: true) == (true, nil), "Q quits one app, held down or not")
        check(press(124) == (true, .side(1)) && press(123) == (true, .side(-1)), "arrows are not Tab")
        keys.end()

        check(SwitcherLayout.order([1, 2, 3, 4, 5], recent: [9, 4, 2, 1], onScreen: [1, 2, 3], current: 1) == [1, 4, 2, 3, 5],
              "last used first, also from another desktop")
        check(SwitcherLayout.order([1, 2], recent: [], onScreen: [2, 1], current: nil) == [2, 1] &&
              SwitcherLayout.order([], recent: [1], onScreen: [1], current: 1).isEmpty, "order without a history")
        let room = CGRect(x: 90, y: 88, width: 1330, height: 805)
        for count in [1, 2, 5, 9, 24, 60] {
            let windows = (0..<count).map { CGSize(width: [1400, 900, 500, 3000][$0 % 4], height: [900, 600, 800, 300][$0 % 4]) }
            let spread = SwitcherLayout.spread(windows, in: room)
            let apart = spread.indices.allSatisfy { a in spread.indices.allSatisfy { a == $0 || !spread[a].intersects(spread[$0]) } }
            check(spread.count == count && apart && spread.allSatisfy { room.insetBy(dx: -1, dy: -1).contains($0) && $0.height > 20 },
                  "\(count) windows spread without touching")
        }
        let grid = SwitcherLayout.spread(Array(repeating: CGSize(width: 1400, height: 900), count: 6), in: room)
        let below = SwitcherLayout.neighbour(of: 0, in: grid, down: true)
        check(grid[below].minY > grid[0].maxY && SwitcherLayout.neighbour(of: below, in: grid, down: false) == 0 &&
              SwitcherLayout.neighbour(of: 0, in: grid, down: false) == 0, "arrow keys between rows")
        do {
            let glass = CGSize(width: 1512, height: 982), whole = CGRect(origin: .zero, size: glass)
            func sizes(_ count: Int) -> [CGSize] {
                (0..<count).map { CGSize(width: [1512, 900, 390, 3000, 420][$0 % 5], height: [945, 600, 800, 300, 420][$0 % 5]) }
            }
            func plan(_ style: SwitcherStyle, _ count: Int) -> SwitcherPlan {
                SwitcherPlan(style, windows: sizes(count), owners: (0..<count).map { $0 / 2 }, screen: glass)
            }
            func poses(_ plan: SwitcherPlan, _ selected: Int, flat: Bool = false) -> [SwitcherPose] {
                plan.frames.indices.map { plan.pose($0, selected: selected, flat: flat) }
            }
            for style in SwitcherStyle.allCases {
                let isRight = [1, 2, 3, 5, 30].allSatisfy { count in
                    let plan = plan(style, count)
                    return plan.frames.count == count && plan.frames.indices.allSatisfy { selected in
                        let all = poses(plan, selected), picked = all[selected], size = plan.frames[selected].size
                        let place = CGRect(x: picked.center.x - size.width * picked.scale / 2, y: picked.center.y - size.height * picked.scale / 2,
                                           width: size.width * picked.scale, height: size.height * picked.scale + SwitcherLayout.label)
                        let isFirst = all.indices.allSatisfy { $0 == selected || all[$0].near < picked.near }
                        return isFirst && picked.light == 1 && picked.opacity == 1 && picked.isNamed && whole.contains(place)
                    }
                }
                check(isRight, "\(style.rawValue): the picked window in front, whole and named")
                check(poses(plan(style, 5), 1, flat: true).allSatisfy { $0.tilt == 0 }, "\(style.rawValue): nothing turned with Reduce motion")
                let five = plan(style, 5)
                check(five.step(from: 4, by: 1, isTab: true) == 0 && SwitcherPlan(style, windows: [], screen: glass).step(from: 0, by: 1, isTab: true) == 0,
                      "\(style.rawValue): Tab goes round")
            }
            for count in [1, 5, 12, 30, 60] {
                let board = plan(.board, count), frames = board.frames
                let apart = frames.indices.allSatisfy { a in frames.indices.allSatisfy { a == $0 || !frames[a].intersects(frames[$0]) } }
                check(apart && whole.contains(board.panel(0)) && frames.allSatisfy { $0.height <= 150 }, "\(count) windows on the board")
            }
            let cards = poses(plan(.cards, 5), 1), middle = glass.width / 2
            check(cards[1].center.x == middle && cards[0].center.x < middle && cards[4].center.x < cards[0].center.x &&
                  cards[2].center.x > middle && cards[3].center.x > cards[2].center.x, "cards: the next to the right, the last to the left")
            check(cards[0].tilt > 0 && cards[2].tilt < 0 && cards[1].tilt == 0 && cards[1].scale > cards[2].scale, "cards: both sides face the middle")
            let pile = poses(plan(.pile, 12), 1), back = [1, 2, 3, 4, 5, 6].map { pile[$0] }
            check(zip(back, back.dropFirst()).allSatisfy { $0.near > $1.near && $0.scale > $1.scale && $0.light > $1.light } &&
                  pile[0].near < pile[11].near && pile[0].opacity == 0, "pile: one behind the other, the one in use last")
            check(plan(.pile, 5).row(from: 1, down: false) == 2 && plan(.cards, 5).row(from: 1, down: false) == 0, "pile and cards: up and down")

            check(SwitcherLayout.byApp([7, 3, 7, 5, 3]) == [0, 2, 1, 4, 3] && SwitcherLayout.groups([7, 7, 3, 3, 5]) == [0..<2, 2..<4, 4..<5] &&
                  SwitcherLayout.groups([]).isEmpty, "apps: in the order of their last used windows")
            let apps = SwitcherPlan(.apps, windows: sizes(14), owners: [1, 1, 2, 3, 3, 3, 4, 4, 4, 4, 4, 4, 4, 4], screen: glass)
            check(apps.step(from: 1, by: 1, isTab: true) == 2 && apps.step(from: 2, by: -1, isTab: true) == 0 && apps.step(from: 0, by: -1, isTab: true) == 6 &&
                  apps.step(from: -1, by: 1, isTab: true) == 0, "apps: Tab picks an app")
            check(apps.step(from: 5, by: 1, isTab: false) == 3 && apps.step(from: 2, by: 1, isTab: false) == 2 && apps.row(from: 3, down: true) == 4 &&
                  apps.frames[apps.row(from: 6, down: true)].minY > apps.frames[6].maxY, "apps: arrows pick one of its windows")
            let shown = poses(apps, 4).map(\.opacity)
            check(shown == [0, 0, 0, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0], "apps: only the windows of the picked one")
            check(apps.frames.allSatisfy { frame in apps.icons.allSatisfy { $0.maxY + 40 < frame.minY } } &&
                  [0, 2, 3, 6].allSatisfy { whole.contains(apps.panel($0)) && apps.panel($0).minY == apps.panel(0).minY && apps.panel($0).width == apps.panel(0).width },
                  "apps: icons above the windows, the panel stays in place")
            let many = SwitcherLayout.icons(40, in: whole.insetBy(dx: 100, dy: 100))
            check(many.count == 40 && many.allSatisfy { whole.contains($0) } && zip(many, many.dropFirst()).allSatisfy { $0.maxX < $1.minX }, "40 apps in a line")
            let small = SwitcherLayout.card(CGSize(width: 230, height: 400), in: CGSize(width: 650, height: 490))
            check(small.height == 400 && SwitcherLayout.card(CGSize(width: 1512, height: 945), in: CGSize(width: 650, height: 490)).width <= 650,
                  "cards: a small window isn't blown up")
        }

        let desktops = Desktops.sorted([["Current Space": ["id64": 3], "Spaces": [["id64": 3, "type": 0], ["id64": 7, "type": 4]]]])
        check(desktops.visible == [3] && desktops.fullScreen == [7], "desktops shown and full screen")
        func far(_ number: UInt32, _ height: CGFloat, _ title: String) -> WindowScene.Entry {
            .init(number: number, pid: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: height), title: title)
        }
        check(WindowScene.real([(far(1, 949, "Movie"), 7), (far(2, 130, "Movie"), 7), (far(3, 600, ""), 7), (far(4, 600, "Notes"), 5)],
                               fullScreen: [7]).map(\.0.number) == [1, 4], "helper windows on other desktops are left out")
        var dark = [UInt8](repeating: 24, count: 240 * 150) // a video that is gone
        check(WindowPictures.isBlank(dark), "a black picture isn't shown")
        for index in 0..<400 { dark[index * 37] = 200 }
        check(!WindowPictures.isBlank(dark), "a dark app's picture is")

        // Measured: a page with a video, a third of it, and the same page after the browser let go of it.
        var page = [UInt8](repeating: 22, count: 24 * 16)
        let withoutVideo = page
        for index in 0..<130 { page[index] = 110 }
        check(WindowPictures.hasLostVideo(from: page, to: withoutVideo), "a black hole doesn't replace the video")
        check(!WindowPictures.hasLostVideo(from: withoutVideo, to: page) && !WindowPictures.hasLostVideo(from: page, to: page) &&
              !WindowPictures.hasLostVideo(from: [], to: withoutVideo), "any other picture is the newer one")

        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        check(WindowScene.isSeen(window, under: []) && WindowScene.isSeen(window, under: [CGRect(x: 100, y: 100, width: 500, height: 600)]),
              "a window partly covered is still seen")
        check(!WindowScene.isSeen(window, under: [CGRect(x: 0, y: 0, width: 500, height: 900), CGRect(x: 490, y: 0, width: 900, height: 900)]),
              "two windows can cover a third")
        check(WindowScene.real([(far(1, 200, ""), 5), (far(2, 700, ""), 5)], fullScreen: []).map(\.0.number) == [2],
              "without titles only the largest")

        check(NotchAlert(style: .symbol("bolt.fill"), title: "충전 중", detail: "82%", value: "82%").shownValue == "82%" &&
              NotchAlert(style: .symbol("x"), title: "제목만").shownValue == "제목만" &&
              NotchAlert(style: .glyph("한"), title: "두벌식").shownValue == nil, "a closed-notch alert shows one value")

        // The card that acts out a feature, beside the settings window.
        do {
            let display = CGRect(x: 0, y: 0, width: 1512, height: 900), card = CGSize(width: 280, height: 210)
            func demo(_ window: CGRect) -> CGRect {
                FeatureDemoLayout.frame(card, row: CGRect(x: window.minX + 200, y: window.minY + 20, width: 500, height: 50), window: window, screen: display)
            }
            check(demo(CGRect(x: 300, y: 200, width: 740, height: 560)).origin == CGPoint(x: 1050, y: 140), "the demo is right of the window, level with its row")
            check(demo(CGRect(x: 700, y: 0, width: 740, height: 560)).origin == CGPoint(x: 410, y: 0), "left without room, and never off the screen")
            let crowded = CGRect(x: 100, y: 300, width: 1400, height: 560)
            check(!demo(crowded).intersects(CGRect(x: 300, y: 320, width: 500, height: 50)) && display.contains(demo(crowded)), "without any room the row stays readable")
            let moment = DemoTime(seconds: 2), stops = [(at: 0.0, place: CGPoint.zero), (at: 2.0, place: CGPoint(x: 10, y: 4)), (at: 4.0, place: CGPoint.zero)]
            check(moment.path(stops) == CGPoint(x: 10, y: 4) && DemoTime(seconds: 4).path(stops) == .zero && DemoTime(seconds: 1.2).path(stops) == .zero,
                  "the demo's pointer waits, then arrives on time")
        }

        // Measured on a 14-inch MacBook Pro: fullscreen Netflix, then a maximized window.
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let belowNotch = CGRect(x: 0, y: 33, width: 1512, height: 949)
        check(FullscreenDetector.covers(belowNotch, screen, ownSpace: true), "fullscreen video beside a real notch")
        check(!FullscreenDetector.covers(belowNotch, screen, ownSpace: false), "a maximized window is not fullscreen")
        check(FullscreenDetector.covers(screen, screen, ownSpace: false), "a player filling the display without its own space")
        check(!FullscreenDetector.covers(CGRect(x: 0, y: 33, width: 1512, height: 68), screen, ownSpace: true) &&
              !FullscreenDetector.covers(CGRect(x: 0, y: 33, width: 756, height: 949), screen, ownSpace: true),
              "toolbars and half-width windows are not fullscreen")
        check(FullscreenDetector.fullscreen([(1, true), (2, false), (3, false)], covered: [3: 7]) == [1, 3],
              "two apps side by side in a fullscreen space hide the notch too")
        check(AwakeManager.turnsOff(byHand: true, awake: true) && !AwakeManager.turnsOff(byHand: false, awake: true) &&
              !AwakeManager.turnsOff(byHand: false, awake: false) && !AwakeManager.turnsOff(byHand: true, awake: false),
              "double-click takes over automatic keep-awake before turning it off")
        check(FullscreenDetector.fullscreenSpaces(in: [
            ["Display Identifier": "A", "Current Space": ["type": 4, "pid": 7]],
            ["Display Identifier": "B", "Current Space": ["type": 0]], ["Display Identifier": "C"],
        ]) == ["A"], "only the display showing a fullscreen space")

        let logo = CGSize(width: 256, height: 256), browser = "com.citrolabs.ego.lite"
        check(MediaPlaybackState.isBrowserLogo(logo, artist: "", album: "", bundle: browser), "browser logo is not a cover")
        check(!MediaPlaybackState.isBrowserLogo(logo, artist: "Channel", album: "", bundle: browser) &&
              !MediaPlaybackState.isBrowserLogo(CGSize(width: 512, height: 512), artist: "", album: "", bundle: browser) &&
              !MediaPlaybackState.isBrowserLogo(logo, artist: "", album: "", bundle: "com.apple.Music") &&
              !MediaPlaybackState.isBrowserLogo(logo, artist: "", album: "", bundle: "com.spotify.client"),
              "real covers stay")

        var feed = MediaFeed()
        func line(_ json: String) -> Bool { feed.apply(Data(json.utf8)) }
        check(!line("noise") && line(#"{"type":"data","diff":false,"payload":{"title":"A","playing":true,"bundleIdentifier":"com.apple.WebKit.GPU","parentApplicationBundleIdentifier":"com.apple.Safari","durationMicros":2500000,"artworkData":"aGk="}}"#) &&
              feed.bundleIdentifier == "com.apple.Safari" && feed.seconds("durationMicros") == 2.5 && feed.artwork == Data("hi".utf8) && feed.artworkChanged,
              "now playing: complete line, browser helper shown as its app")
        check(line(#"{"type":"data","diff":true,"payload":{"playing":false,"parentApplicationBundleIdentifier":null}}"#) && !feed.artworkChanged &&
              feed.string("title") == "A" && feed.artwork != nil && feed.number("playing") == 0 && feed.bundleIdentifier == "com.apple.WebKit.GPU" &&
              line(#"{"type":"data","diff":true,"payload":{"artworkData":null}}"#) && feed.artworkChanged && feed.artwork == nil &&
              line(#"{"type":"data","diff":false,"payload":{}}"#) && feed.isEmpty, "now playing: changes only, removed cover, nothing playing")
        check(MediaCommand.togglePlayPause.arguments == ["send", "2", "--force"] && MediaCommand.seek(12.3456789).arguments == ["seek", "12345679"] &&
              MediaCommand.seek(-1).arguments == ["seek", "0"] && MediaCommand.shuffle(3).arguments == ["shuffle", "3"], "now playing: player commands")
        let leaning = swipe([(-10, 0), (-10, 0), (-10, 0)]).pull, scrolling = swipe(Array(repeating: (1, -30), count: 60)).pull
        check(swipe([(2, 2)]).pull == .zero && leaning.lean.width < -10 && leaning.lean.width > -36 && leaning.lean.height == 0 &&
              abs(leaning.turn - 0.2) < 0.001 && swipe(Array(repeating: (-9, 0), count: 90)).pull.turn == 1 &&
              scrolling.lean.width == 0 && scrolling.turn == 0 && scrolling.lean.height < -6 && scrolling.lean.height > -12,
              "settings swipe: titles and content follow the fingers, within limits")
        let strip = TabStripLayout(large: [70, 80, 60], small: [30, 40, 20], gap: 100)
        let resting = strip.centers(at: 1), halfway = strip.centers(at: 0.5)
        check(resting == [-155, 0, 150] && abs(halfway[0] + halfway[1]) < 0.001 && strip.centers(at: 0)[0] == 0 &&
              strip.centers(at: 2)[2] == 0 && strip.centers(at: -0.2)[0] > 0 && strip.centers(at: 2.2)[2] < 0 &&
              strip.middleWidth(at: 1) == 80 && strip.middleWidth(at: 0.5) == 75 && strip.middleWidth(at: 9) == 60,
              "settings titles: the current tab is always in the middle")
        check(SystemLoadMonitor.cpuPercent(from: [0, 0, 0, 0], to: [20, 5, 75, 0]) == 25 &&
              SystemLoadMonitor.cpuPercent(from: [UInt32.max, 0, 0, 0], to: [24, 0, 75, 0]) == 25 &&
              SystemLoadMonitor.cpuPercent(from: [1, 1, 1, 1], to: [1, 1, 1, 1]) == nil, "CPU use, counter wrap")
        let sky = WeatherReading.parse(Data(#"{"current":{"time":"2026-12-27T17:45","temperature_2m":-2.6,"weather_code":71,"is_day":0}}"#.utf8))
        check(sky?.temperature == -3 && sky?.text == "눈" && sky?.isDay == false && WeatherReading.parse(Data("{}".utf8)) == nil &&
              WeatherReading.url(latitude: 37.26357, longitude: 127.02861)?.query?.contains("latitude=37.26&longitude=127.03&") == true,
              "weather reading and rounded coordinates")
        let reset = Date(timeIntervalSince1970: 1_798_110_000)
        check(UsageLimitMonitor.samePeriod(reset.addingTimeInterval(-0.06), reset.addingTimeInterval(0.12)) &&
              UsageLimitMonitor.samePeriod(nil, nil) && !UsageLimitMonitor.samePeriod(nil, reset) &&
              !UsageLimitMonitor.samePeriod(reset, reset.addingTimeInterval(18_000)), "reset time jitter is the same period")
        let parsed = ClaudeUsageClient.windows(["five_hour":["utilization":NSNull()]])
        check(parsed.first?.percent == 0 && m.valid([], .claude) && m.valid([], .codex), "null utilization and absent first window")
        try await codexUsage(m)
        try await claudeUsage()
        let now = Date()
        m.claudeUsage = AgentProviderUsage(windows:parsed,creditsBalance:nil,fetchedAt:now)
        check(!m.valid([], .claude),"protect previous primary")
        let clock = AgentUsageManager()
        var first: Date?, due: Date?
        var candidates = 0
        for tick in 0..<3600 {
            let time = now.addingTimeInterval(Double(tick))
            if let pending = due, time >= pending {
                candidates += 1
                if clock.completionAllowed(.claude,at:time) {
                    clock.noteAttempt(.claude,now:time)
                    clock.claudeUsage = AgentProviderUsage(windows:parsed,creditsBalance:nil,fetchedAt:time)
                    clock.record(.claude,"completion fixture")
                }
                first=nil; due=nil
            }
            if tick % 10 == 0 {
                let anchor = first ?? time
                first = anchor
                due = time.addingTimeInterval(AgentUsageManager.completionDelay(first:anchor,now:time))
            }
        }
        let requests = clock.hourlyAttempts(.claude, now:now.addingTimeInterval(3600))
        print("SIM 360 completions",candidates,requests,clock.diagnostics.count)
        check(requests==30 && requests==clock.diagnostics.count,"completion rate guard")
    }

    /// A stand-in for an agent CLI; the real ones are never run.
    static func fakeCLI(_ name: String, _ body: String) throws -> String {
        let path = ProcessInfo.processInfo.environment["DALLANG_FIXTURE"]! + "/" + name
        try Data(("#!/usr/bin/python3\nimport sys, json, time, signal, os, subprocess\n" + body).utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        return path
    }

    static func codexUsage(_ manager: AgentUsageManager) async throws {
        let root = ProcessInfo.processInfo.environment["DALLANG_FIXTURE"]!
        func fetch(_ name: String, _ body: String, timeout: Double = 5) async throws -> UsageOutcome {
            let path = try fakeCLI("codex-" + name, body)
            return await Task.detached { CodexUsageClient.fetch(path: path, timeout: timeout) }.value
        }
        let served = try await fetch("ok", """
        def out(text):
            sys.stdout.write(text); sys.stdout.flush()
        assert sys.argv[1:] == ['app-server']
        ready = False
        for line in sys.stdin:
            m = json.loads(line)
            if m['method'] == 'initialize':
                out(json.dumps({'method': 'configWarning', 'params': {}}) + '\\n')
                out(json.dumps({'id': 0, 'result': {'who': m['params']['clientInfo']['name']}}) + '\\n')
            elif m['method'] == 'initialized':
                ready = True
            elif m['method'] == 'account/rateLimits/read' and ready:
                out(json.dumps({'id': 1, 'method': 'server/request', 'params': {}}) + '\\n')
                window = lambda p, w, r: {'usedPercent': p, 'windowDurationMins': w, 'resetsAt': r}
                codex = {'primary': window(35, 300, 1798379040), 'secondary': window(5, 10080, 1798965840), 'planType': 'plus'}
                text = json.dumps({'id': 1, 'result': {'rateLimits': {}, 'rateLimitsByLimitId': {'codex': codex}}}) + '\\n'
                out(text[:40]); time.sleep(0.05); out(text[40:])
        open(sys.argv[0] + '.quit', 'w').close()
        """)
        guard case .loaded(let reading) = served else { fatalError("Codex fixture: \(served)") }
        check(reading.windows.map(\.id) == ["primary_window", "secondary_window"] && reading.windows.map(\.percent) == [35, 5] &&
              reading.windows[0].resetsAt == Date(timeIntervalSince1970: 1_798_379_040) && reading.plan == "plus" &&
              manager.valid(reading.windows, .codex), "Codex app-server usage, split reply")
        check(FileManager.default.fileExists(atPath: root + "/codex-ok.quit"), "Codex app-server told to quit")
        let dead = try await fetch("dead", "sys.exit(1)")
        check(dead == .failed && CodexUsageClient.fetch(path: nil) == .notInstalled, "Codex exits early or is missing")
        let start = Date()
        let hung = try await fetch("hung", """
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        open(sys.argv[0] + '.pid', 'w').write(str(os.getpid()))
        time.sleep(30)
        """, timeout: 0.7)
        let pid = try pid_t(String(contentsOfFile: root + "/codex-hung.pid", encoding: .utf8)) ?? -1
        for _ in 0..<50 where kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        check(hung == .failed && pid > 1 && kill(pid, 0) != 0 && -start.timeIntervalSinceNow < 6, "unresponsive Codex is stopped")

        func error(_ text: String) -> UsageOutcome {
            CodexUsageClient.parse(["id": 1, "error": ["code": -32600, "message": text]])
        }
        check(error("codex account authentication required to read rate limits") == .needsLogin &&
              error("failed to fetch codex rate limits: GET x failed: 401 Unauthorized; body={}") == .needsLogin &&
              error("failed to fetch codex rate limits: GET x failed: 429 Too Many Requests") == .limited &&
              error("Invalid request: unknown variant `account/rateLimits/read`") == .outdated &&
              error("error sending request") == .failed && CodexUsageClient.parse(["id": 1, "result": [String: Any]()]) == .failed,
              "Codex login, limit and version errors")
        let weekly = CodexUsageClient.parse(["result": ["rateLimits": [
            "primary": ["usedPercent": 40, "windowDurationMins": 10080, "resetsAt": NSNull()], "secondary": NSNull()]]])
        guard case .loaded(let only) = weekly else { fatalError("weekly only") }
        check(only.windows.map(\.id) == ["secondary_window"] && only.windows[0].resetsAt == nil, "weekly-only Codex plan")
    }

    static func claudeUsage() async throws {
        let root = ProcessInfo.processInfo.environment["DALLANG_FIXTURE"]!
        let path = try fakeCLI("claude-ok", """
        asked = json.loads(sys.stdin.readline())
        options = sys.argv[1:]
        assert asked['request'] == {'subtype': 'get_usage', 'skip_behaviors': True}
        assert '--no-session-persistence' in options and options[options.index('--setting-sources') + 1] == ''
        print(json.dumps({'type': 'system', 'subtype': 'init'}))
        week = '2026-12-28T15:00:00+00:00'
        limits = {'five_hour': {'utilization': 14, 'resets_at': '2026-12-27T13:30:00.123+00:00'},
                  'seven_day': {'utilization': 80, 'resets_at': week}, 'seven_day_opus': None,
                  'limits': [{'kind': 'session', 'percent': 14}, {'kind': 'weekly_scoped', 'percent': 33, 'resets_at': week,
                              'scope': {'model': {'display_name': 'Fable'}}}]}
        print(json.dumps({'type': 'control_response', 'response': {'subtype': 'success', 'request_id': asked['request_id'],
              'response': {'subscription_type': 'max', 'rate_limits_available': True, 'rate_limits': limits}}}), flush=True)
        sys.stdin.read()
        """)
        let served = await Task.detached { ClaudeUsageClient.fetch(path: path, timeout: 5) }.value
        guard case .loaded(let reading) = served else { fatalError("Claude fixture: \(served)") }
        check(reading.windows.map(\.label) == ["5시간", "주간", "주간 · Fable"] && reading.windows.map(\.percent) == [14, 80, 33] &&
              reading.windows[1].resetsAt == Date(timeIntervalSince1970: 1_798_470_000) && reading.windows[0].resetsAt != nil &&
              reading.plan == "max", "Claude Code usage without a prompt")

        func answer(_ usage: [String: Any]) -> UsageOutcome {
            ClaudeUsageClient.parse(["response": ["subtype": "success", "response": usage] as [String: Any]])
        }
        check(answer(["rate_limits_available": false, "rate_limits": NSNull()]) == .needsLogin &&
              answer(["rate_limits_available": true, "rate_limits": NSNull()]) == .failed &&
              answer([:]) == .outdated &&
              ClaudeUsageClient.parse(["response": ["subtype": "error", "error": "Unsupported control request subtype: get_usage"]]) == .outdated &&
              ClaudeUsageClient.fetch(path: nil) == .notInstalled, "Claude login, outage and version answers")
        let scoped = ClaudeUsageClient.windows(["model_scoped": [["display_name": "Fable", "utilization": 5]],
                                                "limits": [["kind": "weekly_scoped", "percent": 5, "scope": ["model": ["display_name": "Fable"]]] as [String: Any]]])
        check(scoped.count == 1 && scoped[0].percent == 5, "model limit listed once")

        // A helper that ignores the polite signal must not survive the CLI.
        let stuck = try fakeCLI("claude-stuck", """
        child = subprocess.Popen(['/bin/sh', '-c', "trap '' TERM; while :; do /bin/sleep 1; done"])
        open(sys.argv[0] + '.pid', 'w').write(str(child.pid))
        sys.stdout.write('x' * 2000000); sys.stdout.flush()
        time.sleep(30)
        """)
        let start = Date()
        let outcome = await Task.detached { ClaudeUsageClient.fetch(path: stuck, timeout: 1) }.value
        let helper = try pid_t(String(contentsOfFile: root + "/claude-stuck.pid", encoding: .utf8)) ?? -1
        for _ in 0..<50 where kill(helper, 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        check(outcome == .failed && helper > 1 && kill(helper, 0) != 0 && -start.timeIntervalSinceNow < 6,
              "stuck Claude Code is stopped with its helpers")
    }
}
