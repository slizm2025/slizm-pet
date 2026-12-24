import AppKit

@main
struct Smoke {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let suite = "SlizmPetTests.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(1.25, forKey: "slizmpet.scale")
        PetPreferences.migrate(prefs)
        precondition(prefs.double(forKey: "slizmpet.scale") == 1.25)
        precondition(prefs.object(forKey: "slizmpet.edgeMode") == nil)
        prefs.set(false, forKey: "slizmpet.dockOnDrop")
        PetPreferences.migrate(prefs)
        precondition(!prefs.bool(forKey: "slizmpet.dockOnDrop"))
        print("PASS: SlizmPet migration preserves user settings")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let codexURL = url.appendingPathExtension("codex")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: codexURL)
        }
        var now: TimeInterval = 1000
        let store = SantaStateStore(file: url, codexFile: codexURL, clock: { now })
        let cases: [(String, SantaState, String, StudioPhase)] = [
            ("SessionStart", .thinking, "新任务开始啦", .greeting),
            ("PreInvocation", .thinking, "整理思路中...", .thinking),
            ("PreToolUse", .reading, "翻阅文件", .reading),
            ("PreToolUse", .reading, "查阅资料", .searching),
            ("PreToolUse", .running, "浏览网页中", .searching),
            ("PreToolUse", .running, "执行命令", .running),
            ("PreToolUse", .coding, "编辑代码", .coding),
            ("PreToolUse", .coding, "绘制插画中", .drawing),
            ("PreToolUse", .running, "派发小精灵", .dispatch),
            ("PreToolUse", .running, "分派子任务", .dispatch),
            ("PreToolUse", .idle, "等你回复哦", .reply),
            ("PermissionRequest", .idle, "等待授权", .waiting),
            ("PostInvocation", .thinking, "检查进度中...", .checking),
            ("PostToolUse", .oops, "工具出错", .oops),
            ("Interrupt", .idle, "已中断", .paused),
            ("Stop", .idle, "已暂停，喝口可可", .paused),
            ("Stop", .celebrate, "本轮结束", .celebrate),
        ]
        for (event,state,label,expected) in cases {
            precondition(SantaSnapshot(state:state,label:label,event:event,updatedAt:now).phase == expected)
        }
        for phase in StudioPhase.allCases {
            store.preview(phase: phase)
            precondition(store.current.phase == phase && store.current.state == phase.base)
            let line = StatusLine(name: "Antigravity", state: phase.base, label: phase.title(.fortune), phase: phase)
            precondition(!line.activity.symbol.isEmpty && !line.activity.title.isEmpty)
        }
        store.clearPreview()
        print("PASS: 16 preview phases and hook mapping")

        // Verify transient holds (greeting / checking / oops) and PostInvocation -> thinking transition.
        func sendAG(_ event: String, _ state: SantaState, _ label: String, session: String = "s1") throws {
            let data = try JSONSerialization.data(withJSONObject: [
                "state": state.rawValue, "label": label, "event": event, "updatedAt": now, "session": session
            ])
            try data.write(to: url, options: .atomic)
            store.tick()
        }
        try sendAG("SessionStart", .thinking, "新任务开始啦")
        now += 0.008
        try sendAG("PreInvocation", .thinking, "认真思考中...")
        now += 0.5
        store.tick()
        precondition(store.current.phase == .greeting && store.sessions.first?.snapshot.phase == .greeting)
        now += 1.2
        store.tick()
        precondition(store.current.phase == .thinking && store.sessions.first?.snapshot.phase == .thinking)
        now += 1
        try sendAG("PostInvocation", .thinking, "检查进度中...")
        precondition(store.current.phase == .checking)
        now += 3
        store.tick()
        precondition(store.current.phase == .thinking && store.sessions.first?.snapshot.phase == .thinking)
        now += 1
        try sendAG("PostToolUse", .oops, "咦，有点小状况")
        now += 0.016
        try sendAG("PostInvocation", .thinking, "检查进度中...")
        now += 0.01
        try sendAG("PreInvocation", .thinking, "整理思路中...")
        now += 1
        store.tick()
        precondition(store.current.phase == .oops && store.current.state == .oops && store.current.priority == 4)
        now += 2
        store.tick()
        precondition(store.current.phase == .thinking && store.current.priority == 3)
        now += 400
        store.tick()
        precondition(store.sessions.isEmpty)
        print("PASS: transient holds (greeting, checking, oops) and PostInvocation transition")
        func send(_ state: SantaState) throws {
            let data = try JSONSerialization.data(withJSONObject: ["state": state.rawValue, "updatedAt": now])
            try data.write(to: url, options: .atomic)
            store.tick()
            precondition(!store.isManualPreview && store.current.state == state)
        }
        precondition(store.bubbleLines.isEmpty && store.lines.map(\.name) == ["Antigravity", "Codex", "Codex CLI", "agy CLI"])
        try send(.idle)
        precondition(store.bubbleLines.isEmpty)
        now += 1
        try send(.sleep)
        precondition(store.bubbleLines.isEmpty)
        now += 1
        try send(.reading)
        precondition(store.bubbleLines.map(\.name) == ["Antigravity"])
        now += 5
        store.tick()
        precondition(store.bubbleLines.count == 1)
        store.preview(phase: .oops)
        store.preview(phase: .running)
        store.clearPreview()
        precondition(store.current.state == .reading)
        store.preview(phase: .thinking)
        now += 1
        try send(.celebrate)
        now += 8
        store.tick()
        precondition(store.current.state == .idle)
        now += 90
        store.tick()
        precondition(store.current.state == .sleep)
        store.wake()
        precondition(store.current.state == .idle)
        store.preview(phase: .sleep)
        store.wake()
        precondition(!store.isManualPreview && store.current.state == .idle)

        now += 1
        try send(.coding)
        func codex(_ state: SantaState, _ label: String) throws {
            let data = try JSONSerialization.data(withJSONObject: ["state": state.rawValue, "updatedAt": now, "label": label])
            try data.write(to: codexURL, options: .atomic)
            store.tick()
        }
        // The same timestamp across sources must not drop either event.
        try codex(.running, "执行命令")
        precondition(store.lines.map(\.state) == [.coding, .running, .idle, .idle])
        precondition(store.bubbleLines.map(\.name) == ["Antigravity", "Codex"])
        now += 1
        try codex(.celebrate, "本轮结束")
        precondition(store.current.state == .coding && store.lines[1].state == .celebrate)
        precondition(store.bubbleLines.map(\.name) == ["Antigravity"])
        now += 8
        store.tick()
        precondition(store.lines.map(\.state) == [.coding, .idle, .idle, .idle])
        precondition(store.bubbleLines.map(\.name) == ["Antigravity"])
        try codex(.oops, "工具出错")
        precondition(store.current.state == .oops)
        now += 6
        store.tick()
        precondition(store.current.state == .coding)
        try codex(.reading, "查阅资料")
        precondition(store.current.state == .reading)
        store.preview(phase: .sleep)
        store.clearPreview()
        precondition(store.current.state == .reading)
        try Data("bad".utf8).write(to: url)
        store.tick()
        precondition(store.lines.map(\.state) == [.coding, .reading, .idle, .idle])
        now += 300
        store.tick()
        precondition(store.current.state == .idle)
        precondition(store.bubbleLines.isEmpty)
        try codex(.thinking, "思考中")
        precondition(store.bubbleLines.map(\.text) == ["Codex · 思考中"])
        now += 1
        try codex(.celebrate, "本轮结束")
        precondition(store.bubbleLines.first?.state == .celebrate)
        now += 2.5
        store.tick()
        precondition(store.bubbleLines.isEmpty && store.current.state == .celebrate)
        now += 5.5
        store.tick()
        precondition(store.bubbleLines.isEmpty)
        print("PASS: automatic bubble, no hover, single/dual agent, work > 3.2 seconds, completion and dismissal")
        print("PASS: independent events, priorities, expiration, preview recovery and malformed JSON")
    }
}
