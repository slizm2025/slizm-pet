import AppKit
import Foundation

enum PetSkin: String, CaseIterable {
    case fortune
    case studio
    case santa

    var is3D: Bool { self == .studio || self == .fortune }

    var displayName: String {
        "\(shortName) · \(is3D ? "3D" : "2.5D")"
    }

    var shortName: String {
        switch self {
        case .fortune: return "锦福"
        case .studio: return "绘本圣诞"
        case .santa: return "经典圣诞"
        }
    }

    var accessibilityName: String {
        switch self {
        case .fortune: return "锦福"
        case .studio, .santa: return "圣诞老人"
        }
    }

    var snowMenuTitle: String {
        switch self {
        case .fortune: return "飘落花瓣"
        case .studio, .santa: return "飘雪"
        }
    }

    var statusIconPath: String? {
        switch self {
        case .fortune: return Bundle.main.url(forResource: "FortuneIcon", withExtension: "png")?.path
        case .studio, .santa:
            return Bundle.main.url(forResource: "portrait", withExtension: "png", subdirectory: "Sprites")?.path
        }
    }

    func defaultBubble(for state: SantaState) -> String {
        if is3D {
            if self == .fortune && state == .idle { return "抱福小憩" }
            if state == .coding { return "敲键盘写代码" }
            if state == .running { return "执行任务中" }
        }
        return state.defaultBubble
    }
}

enum SantaState: String, CaseIterable, Decodable {
    case idle
    case thinking
    case reading
    case coding
    case running
    case celebrate
    case oops
    case sleep

    var displayName: String {
        switch self {
        case .idle: return "待机（热可可）"
        case .thinking: return "思考中"
        case .reading: return "查阅中"
        case .coding: return "打包礼物（写代码）"
        case .running: return "施展魔法（跑命令）"
        case .celebrate: return "庆祝完成"
        case .oops: return "小状况"
        case .sleep: return "打盹"
        }
    }

    var defaultBubble: String {
        switch self {
        case .idle: return "喝口热可可"
        case .thinking: return "让我想想…"
        case .reading: return "翻阅资料中"
        case .coding: return "打包代码礼物"
        case .running: return "执行任务中"
        case .celebrate: return "搞定啦！"
        case .oops: return "咦，有点小状况"
        case .sleep: return "眯一小会儿…"
        }
    }

}

enum Agent: String, CaseIterable {
    case antigravity = "Antigravity"
    case codex = "Codex"

    var bundleID: String { self == .codex ? "com.openai.codex" : "com.google.antigravity" }
    var runningApp: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
}

// Phases refine the existing hook protocol without adding states to the 2D renderers.
enum StudioPhase: String, CaseIterable {
    case idle, greeting, thinking, reading, searching, coding, drawing, running
    case dispatch, checking, waiting, reply, paused, oops, celebrate, sleep

    var base: SantaState {
        switch self {
        case .idle, .waiting, .reply, .paused: return .idle
        case .greeting, .thinking, .checking: return .thinking
        case .reading, .searching: return .reading
        case .coding, .drawing: return .coding
        case .running, .dispatch: return .running
        case .oops: return .oops
        case .celebrate: return .celebrate
        case .sleep: return .sleep
        }
    }

    func title(_ skin: PetSkin) -> String {
        switch self {
        case .idle: return skin == .fortune ? "待机 · 抱福卷" : "待机 · 喝可可"
        case .greeting: return "收到请求 · 挥手"
        case .thinking: return "思考 · 找灵感"
        case .reading: return "查阅文件 · 看书"
        case .searching: return "检索资料 · 放大镜"
        case .coding: return "编辑代码 · 打字"
        case .drawing: return "绘制插画 · 调色"
        case .running: return "执行命令 · 跑步"
        case .dispatch: return "分派任务 · 送信"
        case .checking: return "整理结果 · 勾清单"
        case .waiting: return "等待授权 · 举牌"
        case .reply: return "等待回复 · 歪头"
        case .paused: return "已中断 · 收手"
        case .oops: return "出错 · 擦汗"
        case .celebrate: return skin == .fortune ? "任务完成 · 举福卷" : "任务完成 · 欢呼"
        case .sleep: return "休眠 · 打盹"
        }
    }
}

struct SantaSnapshot: Equatable {
    var state: SantaState
    var label: String
    var event: String
    var updatedAt: TimeInterval
    var overridePhase: StudioPhase?

    var phase: StudioPhase {
        if let overridePhase { return overridePhase }
        if state == .oops { return .oops }
        switch event {
        case "UserPromptSubmit", "SessionStart": return .greeting
        case "PermissionRequest": return .waiting
        case "Interrupt": return .paused
        case "Stop" where state == .idle: return .paused
        case "PostToolUse", "PostInvocation": return .checking
        default: break
        }
        switch label {
        case "等待回复", "等你回复哦": return .reply
        case "查阅资料", "联网查阅", "逛插件市场", "浏览网页中": return .searching
        case "分派子任务", "派发小精灵": return .dispatch
        case "绘制插画中": return .drawing
        case "翻看清单", "安排定时任务": return .checking
        default: return StudioPhase(rawValue: state.rawValue) ?? .idle
        }
    }

    var priority: Int {
        if phase == .waiting { return 6 }
        if phase == .reply { return 5 }
        switch state {
        case .oops: return 4
        case .reading, .coding, .running, .thinking: return 3
        case .celebrate: return 2
        case .idle, .sleep: return 1
        }
    }

    func presented(at now: TimeInterval) -> Self {
        var result = self
        if (phase == .greeting && now - updatedAt >= 1.7) ||
            (event == "PostToolUse" && phase == .checking && now - updatedAt >= 3) {
            result.overridePhase = .thinking
        }
        return result
    }

    var lifetime: TimeInterval {
        switch state {
        case .oops: return 6
        case .celebrate: return 8
        case .idle where phase == .waiting || phase == .reply: return 300
        case .idle, .sleep: return 12
        case .thinking: return 120
        case .reading, .coding, .running: return 300
        }
    }
}

struct StatusLine: Equatable {
    let name: String
    let state: SantaState
    let label: String
    var phase: StudioPhase?
    var target: SessionKey?
    var count = 1
    var agent: Agent? { Agent(rawValue: name) }
    var attention: Bool { phase == .waiting || phase == .reply }
    var activity: (symbol: String, title: String) {
        switch phase {
        case .greeting: return ("hand.wave", "收到请求")
        case .thinking: return ("sparkles", "思考中")
        case .reading: return ("book", "查阅文件")
        case .searching: return ("magnifyingglass", label == "浏览网页中" ? "浏览网页" : "检索资料")
        case .coding: return ("chevron.left.forwardslash.chevron.right", "编辑代码")
        case .drawing: return ("paintbrush", "绘制插画")
        case .dispatch: return ("paperplane", "分派任务")
        case .checking where label == "安排定时任务": return ("calendar", "安排任务")
        case .checking: return ("checklist", label == "翻看清单" ? "查看清单" : "整理结果")
        case .running where label.contains("工具"): return ("wrench.adjustable", "调用工具")
        case .running: return ("terminal", label.contains("命令") ? "执行命令" : "执行任务")
        case .waiting: return ("lock", "等待授权")
        case .reply: return ("ellipsis.bubble", "等待回复")
        case .paused: return ("pause.circle", "已中断")
        case .oops: return ("exclamationmark.triangle", "出现错误")
        case .celebrate: return ("checkmark.circle", "已完成")
        case .sleep: return ("moon.zzz", "休眠中")
        case .idle, nil: return ("cup.and.saucer", "待机")
        }
    }
    var caption: String { count > 1 ? "\(name) ×\(count)" : name }
    var text: String { "\(caption) · \(label)" }
}

@MainActor
final class SantaStateStore {
    var onChange: ((SantaSnapshot, Bool) -> Void)?
    var activeSkin: PetSkin = .santa
    private(set) var current = SantaSnapshot(state: .idle, label: SantaState.idle.defaultBubble, event: "boot", updatedAt: 0)
    private(set) var isManualPreview = false
    private let files: [Agent: URL]
    private let clock: () -> TimeInterval
    private var idleSince: TimeInterval
    private var pollTimer: Timer?
    private var observed = Set<Agent>()
    private var records: [SessionKey: SessionActivity] = [:]
    private(set) var sessions: [SessionActivity] = []
    private var activityLines: [StatusLine] = []
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var tails: [URL: EventTail] = [:]
    private var nextScan: TimeInterval = 0
    private var logMonitor: CodexLogMonitor?
    private let logRoot: URL?
    private(set) var logsEnabled: Bool
    private let decoder = JSONDecoder()

    private func line(for agent: Agent) -> StatusLine {
        let group = sessions.filter { $0.key.agent == agent }
        guard var result = group.first?.line else {
            return StatusLine(name: agent.rawValue, state: .idle, label: observed.contains(agent) ? "待机" : "尚无事件")
        }
        result.count = group.count
        return result
    }

    var lines: [StatusLine] { Agent.allCases.map(line) }

    var simultaneousWork: Bool {
        !isManualPreview && sessions.filter { $0.snapshot.priority == 3 }.count > 1
    }

    var bubbleLines: [StatusLine] {
        if !activityLines.isEmpty { return activityLines }
        if isManualPreview { return [StatusLine(name: "预览", state: current.state, label: current.label, phase: current.phase)] }
        return []
    }

    private func visibleActivities(at now: TimeInterval) -> [StatusLine] {
        // Terminal animation can continue after the brief completion bubble has gone.
        let active = sessions.filter { ![.idle, .sleep, .celebrate, .paused].contains($0.snapshot.phase) }
        var shown = active
        if active.isEmpty, let latest = sessions.max(by: { $0.snapshot.updatedAt < $1.snapshot.updatedAt }),
           [.celebrate, .paused].contains(latest.snapshot.phase), now - latest.snapshot.updatedAt < 2.5 {
            shown = [latest]
        }
        let rows: [StatusLine] = Agent.allCases.compactMap { agent in
            let group = shown.filter { $0.key.agent == agent }
            guard let first = group.first else { return nil }
            var row = first.line
            row.phase = first.snapshot.presented(at: now).phase
            row.count = group.count
            return row
        }
        return rows.sorted {
            ($0.phase == .waiting ? 2 : $0.attention ? 1 : 0) > ($1.phase == .waiting ? 2 : $1.attention ? 1 : 0)
        }
    }

    init(file: URL? = nil, codexFile: URL? = nil, clock: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.clock = clock
        idleSince = clock()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent(".gemini/santa-pet", isDirectory: true)
        let codex = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".codex")
        logRoot = file == nil && codexFile == nil ? codex.appendingPathComponent("sessions") : nil
        logsEnabled = UserDefaults.standard.object(forKey: "santaPet.logFallback") as? Bool ?? true
        let first = file ?? dir.appendingPathComponent("state.json")
        files = [.antigravity: first, .codex: codexFile ?? (file == nil ? dir.appendingPathComponent("codex.json") : first.appendingPathExtension("codex"))]
    }

    func start() {
        stop()
        for dir in Set(files.values.map { $0.deletingLastPathComponent() }) {
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.tick() } }
            source.setCancelHandler { close(fd) }
            watchers.append(source)
            source.resume()
        }
        tick()
        startLogs()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.clock() >= self.nextScan { self.tick() } else { self.refresh(force: false) }
            }
        }
    }

    func stop() {
        watchers.forEach { $0.cancel() }
        watchers.removeAll()
        logMonitor?.stop()
        logMonitor = nil
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func toggleLogs() {
        logsEnabled.toggle()
        UserDefaults.standard.set(logsEnabled, forKey: "santaPet.logFallback")
        logMonitor?.stop()
        logMonitor = nil
        records = records.filter { !$0.value.fromLog }
        refresh(force: true)
        startLogs()
    }

    private func startLogs() {
        guard logsEnabled, let logRoot else { return }
        let monitor = CodexLogMonitor(root: logRoot)
        logMonitor = monitor
        monitor.start { [weak self, weak monitor] events in
            guard let self, let monitor, self.logMonitor === monitor else { return }
            self.tick(logs: events)
        }
    }

    func preview(_ state: SantaState) {
        isManualPreview = true
        current = SantaSnapshot(state: state, label: activeSkin.defaultBubble(for: state), event: "preview", updatedAt: clock())
        onChange?(current, true)
    }

    func preview(phase: StudioPhase) {
        isManualPreview = true
        current = SantaSnapshot(state: phase.base, label: phase.title(activeSkin), event: "preview",
                                updatedAt: clock(), overridePhase: phase)
        onChange?(current, true)
    }

    func refreshLabelForSkin() {
        if isManualPreview || sessions.isEmpty {
            current.label = activeSkin.is3D && isManualPreview ? current.phase.title(activeSkin) : activeSkin.defaultBubble(for: current.state)
            onChange?(current, true)
        }
    }

    func clearPreview() {
        guard isManualPreview else { return }
        isManualPreview = false
        refresh(force: true)
    }

    func wake() {
        guard current.state == .sleep else { return }
        isManualPreview = false
        idleSince = clock()
        refresh(force: true)
    }

    func tick(logs: [SantaEvent] = []) {
        let now = clock()
        nextScan = now + 3
        var incoming = false
        for (agent, file) in files {
            var batch: [SantaEvent] = []
            for suffix in ["events.previous", "events"] {
                let url = file.appendingPathExtension(suffix)
                tails[url, default: EventTail()].read(url, limit: 300 * 1024) { data in
                    if let raw = try? decoder.decode(SantaEvent.self, from: data) { batch.append(raw) }
                }
            }
            if let data = try? Data(contentsOf: file), let raw = try? decoder.decode(SantaEvent.self, from: data) { batch.append(raw) }
            for raw in batch.sorted(by: { $0.updatedAt < $1.updatedAt }) {
                if accept(raw, agent: agent, now: now) { incoming = true }
            }
        }
        for raw in logs where accept(raw, agent: .codex, now: now, fromLog: true) { incoming = true }
        refresh(force: false, incoming: incoming)
    }

    private func accept(_ raw: SantaEvent, agent: Agent, now: TimeInterval, fromLog: Bool = false) -> Bool {
        guard let state = SantaState(rawValue: raw.state), raw.updatedAt > 0, raw.updatedAt <= now + 5 else { return false }
        observed.insert(agent)
        guard now - raw.updatedAt < 600 else { return false }
        let key = SessionKey(agent: agent, id: SantaEvent.identifier(raw.session) ?? "")
        let old = records[key]
        let snap = SantaSnapshot(state: state, label: raw.label ?? state.defaultBubble, event: raw.event ?? "", updatedAt: raw.updatedAt)
        let turn = SantaEvent.identifier(raw.turn)
        let newTurn = turn != nil && old?.turn != nil && old?.turn != turn
        let starting = ["UserPromptSubmit", "SessionStart"].contains(snap.event)
        if let old {
            let delta = raw.updatedAt - old.snapshot.updatedAt
            guard delta > 0 else { return false }
            if newTurn && !starting && (snap.event == "Stop" || snap.event == "Interrupt") { return false }
            if fromLog && !starting && old.ended && !newTurn { return false }
            if fromLog && !old.fromLog && !newTurn && !["Stop", "Interrupt"].contains(snap.event) {
                if delta < 8 || (old.line.attention && !starting) { return false }
            }
        }
        let restart = starting || newTurn || (old?.ended == true && !["Stop", "Interrupt"].contains(snap.event))
        records[key] = SessionActivity(key: key, snapshot: snap, started: restart ? raw.updatedAt : old?.started ?? raw.updatedAt,
            project: SantaEvent.projectName(raw.project) ?? old?.project, turn: turn ?? old?.turn, fromLog: fromLog)
        return now - raw.updatedAt < snap.lifetime
    }

    private func refresh(force: Bool, incoming: Bool = false) {
        let now = clock()
        let previous = sessions
        let oldLines = activityLines
        // Retain terminal timestamps briefly so late log lines cannot revive finished sessions.
        records = records.filter { now - $0.value.snapshot.updatedAt < 600 }
        sessions = records.values.filter { now - $0.snapshot.updatedAt < $0.snapshot.lifetime }.sorted(by: SessionActivity.first)
        activityLines = visibleActivities(at: now)
        if !previous.isEmpty && sessions.isEmpty { idleSince = now }
        if incoming { isManualPreview = false }
        if isManualPreview {
            if previous != sessions || oldLines != activityLines { onChange?(current, false) }
            return
        }

        let before = current
        if let selected = sessions.first?.snapshot {
            current = selected.presented(at: now)
        } else {
            let state: SantaState = now - idleSince >= 90 ? .sleep : .idle
            current = SantaSnapshot(state: state, label: activeSkin.defaultBubble(for: state), event: "rest", updatedAt: idleSince)
        }
        if force || incoming || current != before || sessions != previous || activityLines != oldLines {
            onChange?(current, force || incoming)
        }
    }
}

