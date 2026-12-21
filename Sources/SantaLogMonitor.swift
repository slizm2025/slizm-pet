import Foundation

// Parsing runs on a private serial queue. Decode only lifecycle metadata, never messages or arguments.
final class CodexLogMonitor {
    private struct Row: Decodable {
        struct Payload: Decodable {
            var type: String?
            var name: String?
            var turn_id: String?
            var cwd: String?
        }
        let timestamp: String
        let type: String
        let payload: Payload

        var activity: (String, String, String)? {
            switch (type, payload.type) {
            case ("event_msg", "task_started"), ("event_msg", "turn_started"): return ("thinking", "思考中", "UserPromptSubmit")
            case ("event_msg", "task_complete"), ("event_msg", "turn_complete"): return ("celebrate", "本轮结束", "Stop")
            case ("event_msg", "turn_aborted"): return ("idle", "已中断", "Interrupt")
            case ("response_item", "web_search_call"): return ("reading", "查阅资料", "PreToolUse")
            case ("response_item", "function_call"), ("response_item", "custom_tool_call"):
                switch payload.name {
                case "apply_patch", "edit", "write": return ("coding", "编辑代码", "PreToolUse")
                case "exec_command", "shell", "bash": return ("running", "执行命令", "PreToolUse")
                case "request_user_input": return ("idle", "等待回复", "PreToolUse")
                case "spawn_agent": return ("running", "分派子任务", "PreToolUse")
                case "view_image", "read_file": return ("reading", "查阅文件", "PreToolUse")
                default: return ("running", "调用工具", "PreToolUse")
                }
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
        struct Metadata: Decodable { let source: String?; let originator: String? }
        let type: String
        let payload: Metadata
    }
    private let root: URL
    private var cursors: [URL: Cursor] = [:]
    private let queue = DispatchQueue(label: "slizmpet.codex.metadata", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let decoder = JSONDecoder()
    private let iso = ISO8601DateFormatter()
    private let seconds = ISO8601DateFormatter()
    private let day = DateFormatter()

    init(root: URL) {
        self.root = root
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

    func scan(now: Date) -> [SantaEvent] {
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
            let initial = cursors[url] == nil
            var cursor = cursors[url] ?? Cursor()
            var batch: [SantaEvent] = []
            // The initial tail often starts long after session_meta. Recheck on rotation.
            var client = cursor.client
            cursor.tail.read(url, limit: 256 * 1024, header: { [decoder] bytes in
                client = nil
                guard let bytes, let row = try? decoder.decode(Header.self, from: bytes), row.type == "session_meta" else { return }
                client = PetClient.codex(source: row.payload.source, originator: row.payload.originator)
            }) { data in
                guard let row = try? decoder.decode(Row.self, from: data) else { return }
                if row.type == "turn_context" || row.type == "session_meta" {
                    cursor.project = SantaEvent.projectName(row.payload.cwd) ?? cursor.project
                    cursor.turn = SantaEvent.identifier(row.payload.turn_id) ?? cursor.turn
                }
                guard let (state, label, name) = row.activity,
                      let time = iso.date(from: row.timestamp) ?? seconds.date(from: row.timestamp),
                      (-5...360).contains(now.timeIntervalSince(time)) else { return }
                cursor.turn = SantaEvent.identifier(row.payload.turn_id) ?? cursor.turn
                batch.append(SantaEvent(state: state, label: label, event: name, updatedAt: time.timeIntervalSince1970,
                                        session: id, project: cursor.project, turn: cursor.turn, client: client))
            }
            cursor.client = client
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
