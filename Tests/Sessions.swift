import AppKit

@main
struct Sessions {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fatalError(String(describing: error)) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let a = dir.appendingPathComponent("state.json"), c = dir.appendingPathComponent("codex.json")
        let journal = c.appendingPathExtension("events")
        let date = Date()
        var now = date.timeIntervalSince1970
        let store = SantaStateStore(file: a, codexFile: c, clock: { now })
        let id = "11111111-1111-4111-8111-1111113fb3c1", second = "22222222-2222-4222-8222-2222221a2c8f"
        func event(_ session: String, _ name: String, _ state: String, _ label: String, _ delta: Double = 0) -> SantaEvent {
            SantaEvent(state: state, label: label, event: name, updatedAt: now + delta, session: session,
                       project: session == id ? "SlizmPet" : session == second ? "Studio" : "winter-garden-design-system", turn: "turn2")
        }
        let encoder = JSONEncoder()
        let agLogs = SessionLogMonitor(root: dir, antigravity: true)
        let transcript = dir.appendingPathComponent("antigravity-cli/brain/\(id)/.system_generated/logs/transcript.jsonl")
        try fm.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: date)
        let rows = """
        {"type":"USER_INPUT","status":"DONE","created_at":"\(stamp)","step_index":1}
        {"type":"PLANNER_RESPONSE","status":"DONE","created_at":"\(stamp)","step_index":2,"tool_calls":[{"name":"edit_file"}]}
        {"type":"PLANNER_RESPONSE","status":"DONE","created_at":"\(stamp)","step_index":3}
        """
        try Data((rows + "\n").utf8).write(to: transcript)
        let batch = agLogs.scan(now: date)
        precondition(batch.map(\.state) == ["thinking", "coding", "celebrate"] && batch.allSatisfy { $0.client == .cli })
        precondition(agLogs.scan(now: date).isEmpty)
        let extraRows = """
        {"type":"PLANNER_RESPONSE","status":"DONE","created_at":"\(stamp)","step_index":4,"tool_calls":[{"name":"create_image"}]}
        {"type":"VIEW_FILE","status":"DONE","created_at":"\(stamp)","step_index":5}
        {"type":"CODE_ACTION","status":"ERROR","created_at":"\(stamp)","step_index":6}
        {"type":"GENERIC","status":"CANCELED","created_at":"\(stamp)","step_index":7}
        """
        let agHandle = try FileHandle(forWritingTo: transcript)
        try agHandle.seekToEnd()
        try agHandle.write(contentsOf: Data((extraRows + "\n").utf8))
        try agHandle.close()
        let extra = agLogs.scan(now: date)
        precondition(extra.map(\.state) == ["coding", "thinking", "oops", "idle"])
        precondition(extra[0].label == "绘制插画中" && extra[1].event == "PostToolUse" && extra[3].event == "Interrupt")
        let isolated = SantaStateStore(file: a, clock: { now })
        isolated.tick(logs: batch, source: .antigravity)
        precondition(isolated.sessions.first?.key.agent == .agyCLI && isolated.current.phase == .celebrate)
        var sound = SessionNotifications()
        precondition(!sound.update(isolated.sessions, now: now))
        let pendingSound = event(second, "PermissionRequest", "idle", "等待授权", 2)
        isolated.tick(logs: [pendingSound])
        precondition(sound.update(isolated.sessions, now: now + 2))
        precondition(!sound.update(isolated.sessions, now: now + 6))
        try fm.removeItem(at: dir.appendingPathComponent("antigravity-cli"))
        store.start()
        defer { store.stop() }
        var data = Data()
        for raw in [event(id, "UserPromptSubmit", "thinking", "思考中", -73),
                    event(second, "UserPromptSubmit", "thinking", "思考中", -22),
                    event(id, "PermissionRequest", "idle", "等待授权", -10),
                    event(second, "PreToolUse", "coding", "编辑代码", -1)] {
            data.append(try encoder.encode(raw)); data.append(10)
        }
        try data.write(to: journal, options: .atomic)
        try encoder.encode(event(second, "PreToolUse", "coding", "编辑代码", -1)).write(to: c, options: .atomic)
        for _ in 0..<50 where store.sessions.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.sessions.count == 2 && store.current.phase == .waiting, "directory watcher did not fire")
        precondition(store.sessions[0].elapsed(now) == "01:13" && store.sessions[1].elapsed(now) == "00:22")
        precondition(store.lines[1].caption == "Codex ×2")
        precondition(store.lines[1].target?.deepLink?.absoluteString == "codex://threads/\(id)")
        precondition(SessionKey(agent: .antigravity, id: id).deepLink == nil)
        precondition(SessionKey(agent: .codex, id: "../new").deepLink == nil)
        try encoder.encode(SantaEvent(state: "running", label: "执行终端命令", event: "PreToolUse", updatedAt: now-15,
                                      session: id, project: "Winter Garden")).write(to: a, options: .atomic)
        store.tick(logs: [event(id, "PreToolUse", "running", "执行命令"), event("demo-1f2d83", "PreToolUse", "reading", "查阅资料", -7)])
        precondition(store.sessions.count == 4 && store.current.phase == .waiting && store.simultaneousWork)
        let bubble = SantaBubbleView()
        bubble.update(store.bubbleLines)
        bubble.setFrameSize(bubble.intrinsicContentSize)
        let image = NSImage(size: bubble.bounds.size)
        image.lockFocus()
        bubble.draw(bubble.bounds)
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/tasks-bubble.png"))
        let tasks = SantaTaskPanel()
        tasks.show(near: .zero, screen: NSScreen.main, tasks: store.sessions)
        guard let panel = tasks.window, let view = panel.contentView else { fatalError("missing panel") }
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0.01
        for mode in [NSAppearance.Name.aqua, .darkAqua] {
            panel.appearance = NSAppearance(named: mode)
            try await Task.sleep(for: .milliseconds(250))
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/tasks-\(mode.rawValue).png"))
        }
        panel.close()
        precondition(tasks.window == nil)
        print("PASS: event notification, simultaneous sessions, grouping, timers, navigation, panel")
        var stale = event(id, "Stop", "celebrate", "本轮结束")
        stale.turn = "turn1"
        store.tick(logs: [stale])
        precondition(store.current.phase == .waiting)
        now += 1
        try encoder.encode(event(id, "Stop", "celebrate", "本轮结束")).write(to: c, options: .atomic)
        store.tick()
        precondition(store.current.phase == .coding)
        precondition(store.bubbleLines.first { $0.agent == .codex }?.count == 2)
        now += 10
        store.tick(logs: [event(id, "PreToolUse", "running", "执行命令"), event(second, "PreToolUse", "reading", "查阅资料")])
        precondition(store.sessions.count == 3 && store.sessions.first?.fromLog == true)
        now += 1
        try encoder.encode(event(second, "PreToolUse", "coding", "编辑代码")).write(to: c, options: .atomic)
        store.tick()
        precondition(store.sessions.first?.fromLog == false && store.current.phase == .coding)
        print("PASS: log fallback, stale turn rejection, no revival after Stop, hook recovery")

        let waitFile = dir.appendingPathComponent("wait.json")
        let fallback = SantaStateStore(file: waitFile, clock: { now })
        try encoder.encode(event(id,"PermissionRequest","idle","等待授权",-301)).write(to: waitFile)
        fallback.tick(logs: [event(id,"PreToolUse","running","执行命令",-2)], source: .antigravity)
        precondition(fallback.sessions.isEmpty)
        fallback.tick(logs: [event(id,"PreToolUse","running","执行命令")], source: .antigravity)
        precondition(fallback.current.phase == .running)
        let turns = SantaStateStore(file: dir.appendingPathComponent("turns"), clock: { now })
        var start = event(id,"UserPromptSubmit","thinking","思考中",-3)
        start.turn = nil
        turns.tick(logs: [event(id,"Stop","celebrate","本轮结束",-4), start,
                          event(id,"PreToolUse","reading","查阅文件",-2), event(id,"Stop","celebrate","本轮结束",-1)])
        precondition(turns.current.phase == .thinking && turns.sessions[0].turn == nil)
        var finish = event(id,"Stop","celebrate","本轮结束")
        finish.turn = "turn3"
        turns.tick(logs: [finish])
        precondition(turns.current.phase == .celebrate && turns.sessions[0].started == now - 3)
        let duplicateFile = dir.appendingPathComponent("duplicate.json")
        let duplicate = SantaStateStore(file: a, codexFile: duplicateFile, clock: { now })
        duplicate.tick(logs: [event(id,"UserPromptSubmit","thinking","思考中",-4)])
        try encoder.encode(start).write(to: duplicateFile)
        duplicate.tick(logs: [event(id,"Stop","celebrate","本轮结束")])
        precondition(duplicate.sessions.first { $0.key.agent == .codex }?.ended == true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd"
        let folder = dir.appendingPathComponent(formatter.string(from: date))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("rollout-\(id).jsonl")
        let monitor = SessionLogMonitor(root: dir)
        func row(_ type: String, _ payload: [String: String]) throws -> Data {
            var line = try JSONSerialization.data(withJSONObject: ["timestamp": ISO8601DateFormatter().string(from: date), "type": type, "payload": payload])
            line.append(10); return line
        }
        var text = try row("turn_context", ["cwd": "/PRIVATE/Project", "turn_id": "turn2"])
        text.append(try row("response_item", ["type": "function_call", "name": "apply_patch", "arguments": "SECRET"]))
        try text.write(to: url)
        let results = monitor.scan(now: date)
        precondition(results.count == 1 && results[0].project == "Project" && results[0].state == "coding")
        let wire = String(decoding: try encoder.encode(results), as: UTF8.self)
        precondition(!wire.contains("SECRET") && !wire.contains("PRIVATE"))
        precondition(monitor.scan(now: date).isEmpty)
        let stop = try row("event_msg", ["type":"task_complete"])
        let writer = try FileHandle(forWritingTo: url)
        try writer.seekToEnd()
        try writer.write(contentsOf: stop.dropLast())
        precondition(monitor.scan(now: date).isEmpty)
        try writer.write(contentsOf: Data([10]))
        precondition(monitor.scan(now: date).first?.event == "Stop")
        try writer.write(contentsOf: row("event_msg", ["type":"task_started"]))
        try writer.write(contentsOf: row("event_msg", ["type":"task_complete", "turn_id":"turn2"]))
        try writer.write(contentsOf: row("response_item", ["type":"reasoning"]))
        try writer.close()
        precondition(monitor.scan(now: date).map(\.turn) == [nil, "turn2", nil])
        try row("event_msg", ["type":"task_started"]).write(to: url, options: .atomic)
        precondition(monitor.scan(now: date).first?.event == "UserPromptSubmit")
        print("PASS: bounded JSONL tail, partial lines, rotation, privacy")

        var large = try row("session_meta", ["source":"cli", "originator":"codex_cli_rs", "cwd":"/PRIVATE/Studio"])
        large.append(Data(repeating: 32, count: 300_000)); large.append(10)
        large.append(try row("event_msg", ["type":"task_started"]))
        try large.write(to: url, options: .atomic)
        let recovered = monitor.scan(now: date).first
        precondition(recovered?.client == .cli && recovered?.project == "Studio" && recovered?.turn == nil)
        var desktop = try row("session_meta", ["source":"vscode", "originator":"Codex Desktop"])
        desktop.append(try row("event_msg", ["type":"task_started"]))
        try desktop.write(to: url, options: .atomic)
        let replacement = monitor.scan(now: date).first
        precondition(replacement?.client == .desktop && replacement?.project == nil)
        let changes = """
        {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"item_completed","item":{"type":"FileChange","status":"completed","changes":"SECRET"}}}
        {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"item_completed","item":{"type":"CommandExecution","status":"failed","command":"SECRET"}}}
        {"timestamp":"\(stamp)","type":"response_item","payload":{"type":"function_call","name":"shell","arguments":{"cmd":"rg SECRET"}}}
        """
        let append = try FileHandle(forWritingTo: url)
        try append.seekToEnd()
        try append.write(contentsOf: Data((changes + "\n").utf8))
        try append.close()
        let parsed = monitor.scan(now: date)
        precondition(parsed.map(\.state) == ["coding", "oops", "reading"])
        let safe = String(decoding: try encoder.encode(parsed), as: UTF8.self)
        precondition(!safe.contains("SECRET"))

        let burst = SantaStateStore(file: dir.appendingPathComponent("burst"), clock: { now })
        burst.tick(logs: [event(id,"PreToolUse","coding","编辑代码",-0.03), event(id,"PostToolUse","thinking","整理结果")])
        precondition(burst.current.phase == .coding && burst.current.state == .coding)
        now += 0.9
        burst.tick()
        precondition(burst.current.phase == .checking)
        burst.tick(logs: [event(id,"PreToolUse","running","执行命令"), event(id,"Stop","celebrate","本轮结束")])
        precondition(burst.current.phase == .celebrate)
        print("PASS: rapid tools, tied terminal timestamps, private completed items and clean rotation")

        var tail = EventTail(), rotated = EventTail(), seen: [String] = []
        let live = dir.appendingPathComponent("rotation.events"), previous = live.appendingPathExtension("previous")
        try Data("old\nla".utf8).write(to: live)
        tail.read(live, limit: 64) { seen.append(String(decoding: $0, as: UTF8.self)) }
        let handle = try FileHandle(forWritingTo: live)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("te\n".utf8))
        try handle.close()
        try fm.moveItem(at: live, to: previous)
        try Data("new\n".utf8).write(to: live)
        rotated.read(previous, limit: 64, rotated: tail) { seen.append(String(decoding: $0, as: UTF8.self)) }
        tail.read(live, limit: 64) { seen.append(String(decoding: $0, as: UTF8.self)) }
        precondition(seen == ["old", "late", "new"])

        let ag = dir.appendingPathComponent("santa-pet/state.json")
        let cx = dir.appendingPathComponent("santa-pet/codex.json")
        try fm.createDirectory(at: ag.deletingLastPathComponent(), withIntermediateDirectories: true)
        let clients = SantaStateStore(file: ag, codexFile: cx, clock: { now })
        for path in [ag,cx] {
            var events = Data()
            for client in [PetClient.desktop, .cli] {
                var raw = event(id,"PreToolUse","coding","编辑代码")
                raw.client = client
                events.append(try encoder.encode(raw)); events.append(10)
            }
            try events.write(to: path.appendingPathExtension("events"))
        }
        clients.tick()
        precondition(Set(clients.bubbleLines.compactMap(\.agent)) == Set(Agent.allCases))
        precondition(clients.sessions.count == 4 && clients.sessions.filter { $0.key.deepLink != nil }.count == 1)
        precondition(clients.sessions.filter { $0.key.agent.isCLI }.allSatisfy { $0.key.agent.runningApp == nil })
        now += 1
        var done = event(id, "Stop", "celebrate", "本轮结束")
        done.client = .cli
        try encoder.encode(done).write(to: ag)
        clients.tick(logs: [done])
        precondition(clients.bubbleLines.map(\.agent) == [.antigravity,.codex])
        let legacy = dir.appendingPathComponent("antigravity-cli/conversations/\(second).db")
        try fm.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: legacy)
        try encoder.encode(event(second,"PreToolUse","coding","编辑代码")).write(to: ag)
        clients.tick()
        precondition(clients.sessions.contains { $0.key == SessionKey(agent: .agyCLI, id: second) })
        let pending = event(second,"PermissionRequest","idle","等待授权")
        try encoder.encode(pending).write(to: cx)
        clients.tick()
        var typed = event(second,"PreToolUse","reading","查阅文件", -1)
        typed.client = .cli
        clients.tick(logs: [typed])
        let matched = clients.sessions.filter { $0.key.id == second && [.codex,.codexCLI].contains($0.key.agent) }
        precondition(matched.count == 1 && matched[0].key.agent == .codexCLI && matched[0].line.attention)
        // Verify long reasoning turns stay visible past 120s and Stop errors linger for 20s.
        var longThink = event("long-think", "PreInvocation", "thinking", "认真思考中...")
        longThink.client = .cli
        try encoder.encode(longThink).write(to: ag)
        clients.tick()
        now += 300
        clients.tick()
        precondition(clients.sessions.contains { $0.key == SessionKey(agent: .agyCLI, id: "long-think") && $0.snapshot.phase == .thinking })
        var stopErr = event("long-think", "Stop", "oops", "任务遇到错误啦")
        stopErr.client = .cli
        try encoder.encode(stopErr).write(to: ag)
        clients.tick()
        now += 15
        clients.tick()
        precondition(clients.sessions.contains { $0.key == SessionKey(agent: .agyCLI, id: "long-think") && $0.snapshot.phase == .oops })
        now += 6
        clients.tick()
        precondition(!clients.sessions.contains { $0.key == SessionKey(agent: .agyCLI, id: "long-think") })
        precondition(SantaEvent.classifyAGTool("swarm_wait").0 == "thinking")
        precondition(SantaEvent.classifyAGTool("run_command", command: "cd /tmp && git -C repo diff").0 == "reading")
        precondition(SantaEvent.classifyAGTool("invoke_subagent", subagent: "image-generator").1 == "绘制插画中")
        precondition(SantaEvent.classifyCodexTool("exec_command", command: "env PATH=/bin apply_patch").0 == "coding")
        precondition(SantaEvent.classifyCodexTool("exec_command", command: "pgrep -x SlizmPet").0 == "reading")
        print("PASS: four independent sources, CLI navigation isolation, old agy records, long thinking and large Codex logs")
    }
}
