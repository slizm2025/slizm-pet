import Foundation

// Parsing runs on a private serial queue. Classify commands in memory only.
final class SessionLogMonitor {
    private static func unquoteArg(_ raw: String?) -> String {
        guard let raw else { return "" }
        if raw.hasPrefix("\""), let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(String.self, from: data) {
            return decoded
        }
        return raw
    }

    private struct AGRow: Decodable {
        struct Call: Decodable {
            let name: String
            let args: [String: String]?
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                name = try c.decode(String.self, forKey: .name)
                if let raw = try? c.decode([String: AnyString].self, forKey: .args) {
                    args = raw.compactMapValues(\.value)
                } else {
                    args = nil
                }
            }
            enum CodingKeys: String, CodingKey { case name, args }
            private struct AnyString: Decodable {
                let value: String?
                init(from decoder: Decoder) throws {
                    value = try? decoder.singleValueContainer().decode(String.self)
                }
            }
        }
        let type, status, created_at: String
        let tool_calls: [Call]?
        let step_index: Int?
        var activity: (String, String, String)? {
            if status == "CANCELED" { return ("idle", "已中断", "Interrupt") }
            if type == "PLANNER_RESPONSE" && status == "ERROR" {
                return ("oops", "任务遇到错误", "Stop")
            }
            // Transcript ERROR_MESSAGE entries are usually non-fatal/retried warnings followed by PLANNER_RESPONSE.
            if type == "ERROR_MESSAGE" {
                return ("oops", "工具出错", "ToolError")
            }
            switch type {
            case "USER_INPUT": return ("thinking", "思考中", "SessionStart")
            case "PLANNER_RESPONSE":
                let calls = tool_calls ?? []
                let picked = calls.reversed().first {
                    let n = $0.name.lowercased()
                    return !n.contains("update_focus") && !n.contains("update_steps")
                } ?? calls.last
                guard let call = picked else {
                    return status == "DONE" ? ("celebrate", "本轮结束", "Stop") : ("thinking", "思考中", "PreInvocation")
                }
                let cmd = SessionLogMonitor.unquoteArg(call.args?["CommandLine"] ?? call.args?["command"] ?? call.args?["cmd"])
                let subagent = SessionLogMonitor.unquoteArg(call.args?["TypeName"] ?? call.args?["type_name"])
                let (state, label) = SantaEvent.classifyAGTool(call.name, command: cmd, subagent: subagent)
                return (state, label, "PreToolUse")
            case "GENERIC", "VIEW_FILE", "GREP_SEARCH", "LIST_DIRECTORY", "CODE_ACTION",
                 "INVOKE_SUBAGENT", "RUN_COMMAND", "FIND_BY_NAME", "SEARCH_WEB", "BROWSER_SUBAGENT":
                if status == "DONE" { return ("thinking", "整理结果", "PostToolUse") }
                if status == "ERROR" { return ("oops", "工具出错", "ToolError") }
                return nil
            default: return nil
            }
        }
    }
    private struct Row: Decodable {
        struct Payload: Decodable {
            struct CompletedItem: Decodable { let type: String; let status: String? }
            struct Shell: Decodable { let cmd, command: String? }
            var type: String?
            var name: String?
            var role: String?
            var phase: String?
            var item: CompletedItem?
            var command = ""
            var turn_id: String?
            var cwd: String?
            enum CodingKeys: String, CodingKey { case type, name, role, phase, arguments, turn_id, cwd, item }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                type = try? c.decode(String.self, forKey: .type)
                name = try? c.decode(String.self, forKey: .name)
                role = try? c.decode(String.self, forKey: .role)
                phase = try? c.decode(String.self, forKey: .phase)
                item = try? c.decode(CompletedItem.self, forKey: .item)
                turn_id = try? c.decode(String.self, forKey: .turn_id)
                cwd = try? c.decode(String.self, forKey: .cwd)
                guard let name = name?.lowercased(),
                      ["bash", "exec_command", "shell", "powershell", "cmd"].contains(name) else { return }
                let shell: Shell?
                if let raw = try? c.decode(String.self, forKey: .arguments) {
                    shell = try? JSONDecoder().decode(Shell.self, from: Data(raw.utf8))
                } else {
                    shell = try? c.decode(Shell.self, forKey: .arguments)
                }
                command = shell?.cmd ?? shell?.command ?? ""
            }
        }
        let timestamp: String
        let type: String
        let payload: Payload

        var activity: (String, String, String)? {
            switch (type, payload.type) {
            case ("event_msg", "task_started"), ("event_msg", "turn_started"): return ("thinking", "思考中", "UserPromptSubmit")
            case ("event_msg", "task_complete"), ("event_msg", "turn_complete"): return ("celebrate", "本轮结束", "Stop")
            case ("event_msg", "turn_aborted"): return ("idle", "已中断", "Interrupt")
            case ("event_msg", "item_completed"):
                switch (payload.item?.type, payload.item?.status) {
                case ("FileChange", "completed"): return ("coding", "编辑代码", "PreToolUse")
                case ("FileChange", "failed"), ("CommandExecution", "failed"): return ("oops", "工具出错", "ToolError")
                default: return nil
                }
            case ("response_item", "reasoning"): return ("thinking", "思考中", "PreInvocation")
            case ("response_item", "message") where payload.role == "assistant" && payload.phase == "commentary":
                return ("thinking", "思考中", "PreInvocation")
            case ("response_item", "web_search_call"): return ("reading", "查阅资料", "PreToolUse")
            case ("response_item", "function_call"), ("response_item", "custom_tool_call"):
                let (state, label) = SantaEvent.classifyCodexTool(payload.name ?? "", command: payload.command)
                return (state, label, "PreToolUse")
            case ("response_item", "function_call_output"), ("response_item", "custom_tool_call_output"):
                return ("thinking", "整理结果", "PostToolUse")
            default: return nil
            }
        }
    }

    private struct Cursor {
        var tail = EventTail()
        var project: String?
        var turn: String?
        var client: PetClient?
    }
    private struct Header: Decodable {
        struct Metadata: Decodable { let source: String?; let originator: String?; let cwd: String? }
        let type: String
        let payload: Metadata
    }
    private let root: URL
    private let antigravity: Bool
    private var cursors: [URL: Cursor] = [:]
    private let queue = DispatchQueue(label: "slizmpet.session.metadata", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let decoder = JSONDecoder()
    private let iso = ISO8601DateFormatter()
    private let seconds = ISO8601DateFormatter()
    private let day = DateFormatter()

    init(root: URL, antigravity: Bool = false) {
        self.root = root
        self.antigravity = antigravity
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy/MM/dd"
    }

    func start(_ receive: @escaping @MainActor ([SantaEvent]) -> Void) {
        let source = DispatchSource.makeTimerSource(queue: queue)
        timer = source
        source.schedule(deadline: .now(), repeating: 2, leeway: .milliseconds(300))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let events = self.scan(now: Date())
            if !events.isEmpty { DispatchQueue.main.async { receive(events) } }
        }
        source.resume()
    }

    func stop() { timer?.cancel(); timer = nil }

    private func scanAG(now: Date) -> [SantaEvent] {
        var candidates: [(URL, Date, String, PetClient)] = []
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        for name in ["antigravity", "antigravity-ide", "antigravity-cli"] {
            let brain = root.appendingPathComponent("\(name)/brain")
            guard let dirs = try? FileManager.default.contentsOfDirectory(at: brain, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for dir in dirs {
                let id = dir.lastPathComponent.lowercased()
                let url = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
                guard UUID(uuidString: id) != nil, let info = try? url.resourceValues(forKeys: keys),
                      info.isRegularFile == true, let stamp = info.contentModificationDate,
                      now.timeIntervalSince(stamp) < 300, url.resolvingSymlinksInPath().path == url.standardizedFileURL.path else { continue }
                candidates.append((url, stamp, id, name == "antigravity-cli" ? .cli : .desktop))
            }
        }
        var next: [URL: Cursor] = [:], events: [SantaEvent] = []
        for (url, _, id, client) in candidates.sorted(by: { $0.1 > $1.1 }).prefix(24) {
            var cursor = cursors[url] ?? Cursor()
            cursor.tail.read(url, limit: 256 * 1024) { data in
                guard let row = try? decoder.decode(AGRow.self, from: data), let (state, label, event) = row.activity,
                      let time = iso.date(from: row.created_at) ?? seconds.date(from: row.created_at),
                      (-5...360).contains(now.timeIntervalSince(time)) else { return }
                // Transcripts have second resolution. Preserve step order without crossing into the next second.
                let offset = Double(min(999999, max(0, row.step_index ?? 0))) / 1e6
                events.append(SantaEvent(state: state, label: label, event: event, updatedAt: time.timeIntervalSince1970 + offset,
                                         session: id, client: client))
            }
            next[url] = cursor
        }
        cursors = next
        return events
    }

    func scan(now: Date) -> [SantaEvent] {
        if antigravity { return scanAG(now: now) }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        var candidates: [(URL, Date)] = []
        for date in [now, Calendar.current.date(byAdding: .day, value: -1, to: now)!] {
            let folder = root.appendingPathComponent(day.string(from: date))
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
            for url in files where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
                guard let meta = try? url.resourceValues(forKeys: keys), meta.isRegularFile == true, meta.isSymbolicLink != true,
                      let modified = meta.contentModificationDate, now.timeIntervalSince(modified) < 300 else { continue }
                candidates.append((url, modified))
            }
        }
        var events: [SantaEvent] = []
        var next: [URL: Cursor] = [:]
        for (url, _) in candidates.sorted(by: { $0.1 > $1.1 }).prefix(24) {
            let id = String(url.deletingPathExtension().lastPathComponent.suffix(36)).lowercased()
            guard UUID(uuidString: id) != nil else { continue }
            var initial = false
            var cursor = cursors[url] ?? Cursor()
            var batch: [SantaEvent] = []
            // The initial tail often starts long after session_meta. Recheck on rotation.
            var tail = cursor.tail
            tail.read(url, limit: 256 * 1024, header: { [decoder] bytes in
                initial = true
                cursor = Cursor()
                guard let bytes, let row = try? decoder.decode(Header.self, from: bytes), row.type == "session_meta" else { return }
                cursor.client = PetClient.codex(source: row.payload.source, originator: row.payload.originator)
                cursor.project = SantaEvent.projectName(row.payload.cwd)
            }) { data in
                guard let row = try? decoder.decode(Row.self, from: data) else { return }
                if row.type == "turn_context" || row.type == "session_meta" {
                    cursor.project = SantaEvent.projectName(row.payload.cwd) ?? cursor.project
                    cursor.turn = SantaEvent.identifier(row.payload.turn_id) ?? cursor.turn
                }
                guard let (state, label, name) = row.activity,
                      let time = iso.date(from: row.timestamp) ?? seconds.date(from: row.timestamp),
                      (-5...360).contains(now.timeIntervalSince(time)) else { return }
                let turn = SantaEvent.identifier(row.payload.turn_id)
                if name == "UserPromptSubmit" || (turn != nil && name != "Stop" && name != "Interrupt") {
                    cursor.turn = turn
                }
                if initial { batch.removeAll(keepingCapacity: true) }
                batch.append(SantaEvent(state: state, label: label, event: name, updatedAt: time.timeIntervalSince1970,
                                        session: id, project: cursor.project, turn: turn ?? cursor.turn, client: cursor.client))
            }
            cursor.tail = tail
            next[url] = cursor
            if initial, var latest = batch.last {
                // Recover only the latest state. Expired terminal events clear stale work in the store.
                latest.project = cursor.project
                events.append(latest)
            } else {
                events.append(contentsOf: batch)
            }
        }
        cursors = next
        return events
    }
}
