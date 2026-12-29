import AppKit
import Foundation

enum PetPreferences {
    static func migrate(_ defaults: UserDefaults = .standard) {
        let marker = "slizmpet.migratedPreferences"
        guard !defaults.bool(forKey: marker) else { return }
        // Import only supported settings, never the retired automatic docking flag.
        for id in ["local.santapet.studio4", "local.slizm.pet"] {
            guard let old = defaults.persistentDomain(forName: id) else { continue }
            for key in ["skin", "scale", "originX", "originY", "dockOnDrop", "showSnow",
                        "activityBubble", "quiet", "logFallback"] {
                let name = "slizmpet.\(key)"
                if defaults.object(forKey: name) == nil, let value = old["santaPet.\(key)"] {
                    defaults.set(value, forKey: name)
                }
            }
        }
        defaults.set(true, forKey: marker)
    }
}

enum PetSkin: String, CaseIterable {
    case fortune
    case studio

    var displayName: String {
        shortName
    }

    var shortName: String {
        switch self {
        case .fortune: return "锦福"
        case .studio: return "绘本圣诞"
        }
    }

    var accessibilityName: String {
        switch self {
        case .fortune: return "锦福"
        case .studio: return "圣诞老人"
        }
    }

    var snowMenuTitle: String {
        switch self {
        case .fortune: return "飘落花瓣"
        case .studio: return "飘雪"
        }
    }

    func defaultBubble(for state: SantaState) -> String {
        if self == .fortune && state == .idle { return "抱福小憩" }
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

    var defaultBubble: String {
        switch self {
        case .idle: return "喝口热可可"
        case .thinking: return "让我想想…"
        case .reading: return "翻阅资料中"
        case .coding: return "敲键盘写代码"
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
    case codexCLI = "Codex CLI"
    case agyCLI = "agy CLI"

    var isCLI: Bool { self == .codexCLI || self == .agyCLI }
    var bundleID: String { self == .codex ? "com.openai.codex" : "com.google.antigravity" }
    var runningApp: NSRunningApplication? { isCLI ? nil : NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
}

// Phases refine the existing hook protocol without changing its wire format.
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
    var holdPhase: StudioPhase?
    var holdUntil: TimeInterval = 0
    var toolPhase: StudioPhase?
    var toolUntil: TimeInterval = 0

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
        if let toolPhase, now < toolUntil {
            result.overridePhase = toolPhase
            result.state = toolPhase.base
            return result
        }
        if let holdPhase {
            if now < holdUntil {
                result.overridePhase = holdPhase
                if holdPhase == .oops { result.state = .oops }
            } else {
                result.overridePhase = .thinking
            }
            return result
        }
        if (phase == .greeting && now - updatedAt >= 1.7) ||
            (["PostToolUse", "PostInvocation"].contains(event) && phase == .checking && now - updatedAt >= 3) {
            result.overridePhase = .thinking
        }
        return result
    }

    var lifetime: TimeInterval {
        switch state {
        case .oops: return event == "Stop" ? 20 : 6
        case .celebrate: return 8
        case .idle where phase == .waiting || phase == .reply: return 300
        case .idle, .sleep: return 12
        case .thinking: return 360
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
    var activeSkin: PetSkin = .fortune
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
    private struct SnapshotStamp: Equatable {
        let inode: ino_t
        let sec: Int
        let nsec: Int
        let size: off_t
    }
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var coalesceTick: DispatchWorkItem?
    private var tails: [URL: EventTail] = [:]
    private var snapshotStamps: [URL: SnapshotStamp] = [:]
    private var nextScan: TimeInterval = 0
    private var logMonitor: SessionLogMonitor?
    private var agMonitor: SessionLogMonitor?
    private(set) var agLogsEnabled = UserDefaults.standard.object(forKey: "slizmpet.agLogFallback") as? Bool ?? true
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
        let sessionsRoot = ProcessInfo.processInfo.environment["SLIZMPET_SESSIONS"].map { URL(fileURLWithPath: $0) }
        logRoot = file == nil && codexFile == nil ? (sessionsRoot ?? codex.appendingPathComponent("sessions")) : nil
        logsEnabled = UserDefaults.standard.object(forKey: "slizmpet.logFallback") as? Bool ?? true
        let first = file ?? dir.appendingPathComponent("state.json")
        files = [.antigravity: first, .codex: codexFile ?? (file == nil ? dir.appendingPathComponent("codex.json") : first.appendingPathExtension("codex"))]
    }

    func start() {
        stop()
        for dir in Set(files.values.map { $0.deletingLastPathComponent() }) {
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.scheduleTick() }
            }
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

    private func scheduleTick() {
        // Coalesce multi-step atomic hook writes (append + tmp + rename) and parallel tool bursts.
        guard coalesceTick == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.coalesceTick = nil
                self.tick()
            }
        }
        coalesceTick = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20), execute: work)
    }

    func stop() {
        coalesceTick?.cancel()
        coalesceTick = nil
        watchers.forEach { $0.cancel() }
        watchers.removeAll()
        logMonitor?.stop()
        logMonitor = nil
        agMonitor?.stop()
        agMonitor = nil
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func toggleLogs(antigravity: Bool = false) {
        if antigravity {
            agLogsEnabled.toggle()
            UserDefaults.standard.set(agLogsEnabled, forKey: "slizmpet.agLogFallback")
            agMonitor?.stop()
            agMonitor = nil
        } else {
            logsEnabled.toggle()
            UserDefaults.standard.set(logsEnabled, forKey: "slizmpet.logFallback")
            logMonitor?.stop()
            logMonitor = nil
        }
        records = records.filter { !$0.value.fromLog || ([Agent.antigravity, .agyCLI].contains($0.key.agent) != antigravity) }
        refresh(force: true)
        startLogs()
    }

    private func startLogs() {
        guard let logRoot else { return }
        if agLogsEnabled, agMonitor == nil, let file = files[.antigravity] {
            let monitor = SessionLogMonitor(root: file.deletingLastPathComponent().deletingLastPathComponent(), antigravity: true)
            agMonitor = monitor
            monitor.start { [weak self, weak monitor] events in
                guard let self, let monitor, self.agMonitor === monitor else { return }
                self.tick(logs: events, source: .antigravity)
            }
        }
        guard logsEnabled, logMonitor == nil else { return }
        let monitor = SessionLogMonitor(root: logRoot)
        logMonitor = monitor
        monitor.start { [weak self, weak monitor] events in
            guard let self, let monitor, self.logMonitor === monitor else { return }
            self.tick(logs: events)
        }
    }

    func preview(phase: StudioPhase) {
        isManualPreview = true
        current = SantaSnapshot(state: phase.base, label: phase.title(activeSkin), event: "preview",
                                updatedAt: clock(), overridePhase: phase)
        onChange?(current, true)
    }

    func refreshLabelForSkin() {
        if isManualPreview || sessions.isEmpty {
            current.label = isManualPreview ? current.phase.title(activeSkin) : activeSkin.defaultBubble(for: current.state)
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

    private func readSnapshot(_ url: URL) -> SantaEvent? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= 65536 else { return nil }
        let stamp = SnapshotStamp(inode: info.st_ino, sec: info.st_mtimespec.tv_sec,
                                  nsec: info.st_mtimespec.tv_nsec, size: info.st_size)
        if snapshotStamps[url] == stamp { return nil }
        guard let data = try? file.read(upToCount: 65536),
              let raw = try? decoder.decode(SantaEvent.self, from: data) else { return nil }
        snapshotStamps[url] = stamp
        return raw
    }

    func tick(logs: [SantaEvent] = [], source: Agent = .codex) {
        let now = clock()
        nextScan = now + 3
        var incoming = false
        for (agent, file) in files {
            var batch: [SantaEvent] = []
            let journal = file.appendingPathExtension("events")
            let rotated = tails[journal]
            for url in [journal.appendingPathExtension("previous"), journal] {
                tails[url, default: EventTail()].read(url, limit: 300 * 1024, rotated: url == journal ? nil : rotated) { data in
                    if let raw = try? decoder.decode(SantaEvent.self, from: data) { batch.append(raw) }
                }
            }
            if let raw = readSnapshot(file) { batch.append(raw) }
            for raw in batch.sorted(by: { $0.updatedAt < $1.updatedAt }) {
                if accept(raw, agent: agent, now: now) { incoming = true }
            }
        }
        for raw in logs where accept(raw, agent: source, now: now, fromLog: true) { incoming = true }
        refresh(force: false, incoming: incoming)
    }

    private func accept(_ raw: SantaEvent, agent: Agent, now: TimeInterval, fromLog: Bool = false) -> Bool {
        guard let state = SantaState(rawValue: raw.state), raw.updatedAt > 0, raw.updatedAt <= now + 5 else { return false }
        guard now - raw.updatedAt < 600 else { return false }
        let id = SantaEvent.identifier(raw.session) ?? ""
        var client = raw.client
        if client == nil, agent == .antigravity, let root = files[agent]?.deletingLastPathComponent().deletingLastPathComponent() {
            client = PetClient.antigravity(session: id, root: root)
        }
        let cli: Agent = agent == .codex ? .codexCLI : .agyCLI
        let desktopKey = SessionKey(agent: agent, id: id)
        let cliKey = SessionKey(agent: cli, id: id)
        if client == nil, !id.isEmpty, records[cliKey] != nil {
            // An untagged fallback must not create a duplicate desktop row or close both clients.
            guard records[desktopKey] == nil else { return false }
            client = .cli
        }
        let key = client == .cli ? cliKey : desktopKey
        // A typed session_meta can arrive after an old hook. Preserve the hook's priority and timer.
        if client == .cli, !id.isEmpty, records[cliKey] == nil, var legacy = records[desktopKey], legacy.unclassified {
            records[desktopKey] = nil
            legacy.key = cliKey
            legacy.unclassified = false
            records[cliKey] = legacy
        } else if client == .desktop {
            records[desktopKey]?.unclassified = false
        }
        observed.insert(key.agent)
        let old = records[key]
        var snap = SantaSnapshot(state: state, label: raw.label ?? state.defaultBubble, event: raw.event ?? "", updatedAt: raw.updatedAt)
        let turn = SantaEvent.identifier(raw.turn)
        let newTurn = turn != nil && old?.turn != nil && old?.turn != turn
        let starting = ["UserPromptSubmit", "SessionStart"].contains(snap.event)
        let ending = ["Stop", "Interrupt"].contains(snap.event) || snap.state == .celebrate
        if let old {
            let delta = raw.updatedAt - old.snapshot.updatedAt
            if let turn, turn == old.previousTurn { return false }
            guard delta > 0 || (delta == 0 && ending && !old.ended) else { return false }
            if newTurn && !starting && ending { return false }
            if old.ended && !starting && !ending && !newTurn && turn != nil && old.turn != nil { return false }
            if fromLog && !starting && old.ended && !newTurn { return false }
            if fromLog && !old.fromLog && !newTurn && !ending {
                let pending = old.line.attention && delta < old.snapshot.lifetime
                if delta < 8 || (pending && !starting) { return false }
            }
        }
        // Show even a very short tool through the first successful result, without
        // delaying prompts, errors or completion or resetting the checking timer.
        switch (snap.phase, snap.event) {
        case (.coding, "PreToolUse"), (.reading, "PreToolUse"), (.running, "PreToolUse"),
             (.drawing, "PreToolUse"), (.searching, "PreToolUse"), (.dispatch, "PreToolUse"):
            snap.toolPhase = snap.phase
            snap.toolUntil = raw.updatedAt + 0.8
        case (.thinking, "PreInvocation"), (.checking, "PostToolUse"), (.checking, "PostInvocation"):
            if let old, !newTurn, raw.updatedAt < old.snapshot.toolUntil {
                snap.toolPhase = old.snapshot.toolPhase
                snap.toolUntil = old.snapshot.toolUntil
            }
        default: break
        }
        let inherited: (StudioPhase, TimeInterval)? = {
            guard let old, !newTurn, !old.ended else { return nil }
            let s = old.snapshot
            if let hp = s.holdPhase, raw.updatedAt < s.holdUntil { return (hp, s.holdUntil) }
            if s.phase == .greeting && raw.updatedAt < s.updatedAt + 1.7 { return (.greeting, s.updatedAt + 1.7) }
            if s.phase == .checking && ["PostToolUse", "PostInvocation"].contains(s.event) && raw.updatedAt < s.updatedAt + 3 {
                return (.checking, s.updatedAt + 3)
            }
            if s.phase == .oops && !old.ended && raw.updatedAt < s.updatedAt + 3 { return (.oops, s.updatedAt + 3) }
            return nil
        }()
        if let (hp, until) = inherited {
            switch (snap.phase, snap.event) {
            case (.thinking, "PreInvocation"), (.checking, "PostInvocation"):
                snap.holdPhase = hp
                snap.holdUntil = until
            case (.checking, "PostToolUse") where hp == .oops:
                snap.holdPhase = hp
                snap.holdUntil = until
            default: break
            }
        }
        let restart = starting || newTurn || (old?.ended == true && !ending)
        // An unnumbered prompt must not inherit the previous turn's identity.
        let retire = newTurn || (starting && turn == nil && old?.ended == true)
        let previousTurn = (retire ? old?.turn : nil) ?? old?.previousTurn
        records[key] = SessionActivity(key: key, snapshot: snap, started: restart ? raw.updatedAt : old?.started ?? raw.updatedAt,
            project: SantaEvent.projectName(raw.project) ?? old?.project, turn: turn ?? (starting ? nil : old?.turn),
            previousTurn: previousTurn, fromLog: fromLog,
            unclassified: client == nil && (old?.unclassified ?? true))
        return now - raw.updatedAt < snap.lifetime
    }

    private func refresh(force: Bool, incoming: Bool = false) {
        let now = clock()
        let previous = sessions
        let oldLines = activityLines
        // Retain terminal timestamps briefly so late log lines cannot revive finished sessions.
        records = records.filter { now - $0.value.snapshot.updatedAt < 600 }
        sessions = records.values
            .filter { now - $0.snapshot.updatedAt < $0.snapshot.lifetime }
            .map { activity in
                var presented = activity
                presented.snapshot = activity.snapshot.presented(at: now)
                return presented
            }
            .sorted(by: SessionActivity.first)
        activityLines = visibleActivities(at: now)
        if !previous.isEmpty && sessions.isEmpty { idleSince = now }
        if incoming { isManualPreview = false }
        if isManualPreview {
            if previous != sessions || oldLines != activityLines { onChange?(current, false) }
            return
        }

        let before = current
        if let selected = sessions.first?.snapshot {
            current = selected
        } else {
            let state: SantaState = now - idleSince >= 90 ? .sleep : .idle
            current = SantaSnapshot(state: state, label: activeSkin.defaultBubble(for: state), event: "rest", updatedAt: idleSince)
        }
        if force || incoming || current != before || sessions != previous || activityLines != oldLines {
            onChange?(current, force || incoming)
        }
    }
}

