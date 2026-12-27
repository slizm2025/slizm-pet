import Foundation

enum PetClient: String, Codable, Sendable {
    case desktop, cli

    static func antigravity(session: String?, root: URL) -> Self? {
        guard let id = SantaEvent.identifier(session) else { return nil }
        // Shared plugin, separate stores. Only test existence; never open the databases.
        func exists(_ name: String) -> Bool {
            let base = root.appendingPathComponent(name)
            return ["conversations/\(id).db", "brain/\(id)"].contains {
                FileManager.default.fileExists(atPath: base.appendingPathComponent($0).path)
            }
        }
        let cli = exists("antigravity-cli"), desktop = exists("antigravity") || exists("antigravity-ide")
        guard cli != desktop else { return nil }
        return cli ? .cli : .desktop
    }

    static func codex(source: String?, originator: String?) -> Self? {
        if originator?.lowercased() == "codex desktop" { return .desktop }
        if ["cli", "exec"].contains(source?.lowercased()) || originator?.lowercased() == "codex_cli_rs" { return .cli }
        return nil
    }
}

// Shared wire format. Deliberately no free-form tool arguments or conversation text.
struct SantaEvent: Codable, Sendable {
    let state: String
    let label: String?
    let event: String?
    let updatedAt: TimeInterval
    var session: String?
    var project: String?
    var turn: String?
    var client: PetClient?

    static func identifier(_ raw: String?) -> String? {
        guard let raw, (1...100).contains(raw.utf8.count),
              raw.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        return raw.lowercased()
    }

    static func projectName(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        guard let leaf = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last,
              leaf != ".", leaf != "..", !leaf.hasSuffix(":"), leaf.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return String(leaf.prefix(64))
    }

    // In-memory command/tool classifiers mirroring crates/pet-core/src/lib.rs.
    // Never store or emit raw commands or tool arguments.
    static func unwrapShellCommand(_ command: String) -> Substring {
        var rest = command.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        for _ in 0..<8 {
            let sepRange: Range<Substring.Index>? = [rest.range(of: "&&"), rest.range(of: ";")]
                .compactMap { $0 }
                .min(by: { $0.lowerBound < $1.lowerBound })
            if let sep = sepRange {
                let prefix = rest[..<sep.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                let head = prefix.split(whereSeparator: { $0.isWhitespace }).first?
                    .split(whereSeparator: { $0 == "/" || $0 == "\\" }).last
                    .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased() } ?? ""
                if ["cd", "export", "source", ".", "set", "ulimit"].contains(head) {
                    rest = rest[sep.upperBound...].drop(while: { $0.isWhitespace })
                    continue
                }
            }
            let lower = rest.lowercased()
            if lower.hasPrefix("env ") || lower.hasPrefix("env\t") {
                var slice = rest.dropFirst(3).drop(while: { $0.isWhitespace })
                while let tok = slice.split(whereSeparator: { $0.isWhitespace }).first {
                    if tok.hasPrefix("-") || tok.contains("=") {
                        slice = slice[tok.endIndex...].drop(while: { $0.isWhitespace })
                    } else {
                        break
                    }
                }
                if !slice.isEmpty && slice.count < rest.count {
                    rest = slice
                    continue
                }
            }
            if let tok = rest.split(whereSeparator: { $0.isWhitespace }).first,
               let eq = tok.firstIndex(of: "=") {
                let key = tok[..<eq]
                if !key.isEmpty && key.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 }) {
                    let next = rest[tok.endIndex...].drop(while: { $0.isWhitespace })
                    if !next.isEmpty {
                        rest = next
                        continue
                    }
                }
            }
            break
        }
        return rest
    }

    static func classifyShellCommand(_ command: String) -> (String, String) {
        let tokens = unwrapShellCommand(command).split(whereSeparator: { $0.isWhitespace })
        let rawFirst = tokens.first?.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased() } ?? ""
        let first = rawFirst.hasSuffix(".exe") ? String(rawFirst.dropLast(4)) : rawFirst
        if first == "apply_patch" { return ("coding", "编辑代码") }
        if first == "sed" {
            let inPlace = tokens.dropFirst().prefix(4).contains { $0 == "-i" || $0.hasPrefix("-i") || $0.hasPrefix("--in-place") }
            return inPlace ? ("coding", "编辑代码") : ("reading", "查阅文件")
        }
        if first == "git" {
            var idx = 1
            while idx + 1 < tokens.count && ["-C", "-c", "--git-dir", "--work-tree"].contains(String(tokens[idx])) {
                idx += 2
            }
            if idx < tokens.count,
               ["status", "diff", "log", "show", "branch", "ls-files", "rev-parse", "blame", "grep", "reflog", "remote", "ls-remote"].contains(String(tokens[idx])) {
                return ("reading", "查阅文件")
            }
            return ("running", "执行命令")
        }
        if first == "defaults" {
            if tokens.count > 1 && ["read", "find", "domains"].contains(String(tokens[1])) {
                return ("reading", "查阅文件")
            }
            return ("running", "执行命令")
        }
        if ["cat", "ls", "rg", "grep", "find", "fd", "head", "tail", "wc", "pwd", "stat",
            "less", "nl", "file", "tree", "which", "diff", "ps", "pgrep", "plutil", "shasum",
            "dir", "type", "get-content", "get-childitem", "select-string", "findstr"].contains(first) {
            return ("reading", "查阅文件")
        }
        return ("running", "执行命令")
    }

    static func classifyAGTool(_ toolName: String, command: String = "", subagent: String = "") -> (String, String) {
        let t = toolName.lowercased()
        if t.contains("run_command") {
            if !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let (state, label) = classifyShellCommand(command)
                if state != "running" { return (state, label) }
            }
            return ("running", "执行终端命令")
        }
        if t.contains("invoke_subagent") {
            let kind = subagent.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"")).lowercased()
            if kind.contains("image") { return ("coding", "绘制插画中") }
            if kind.contains("browser") { return ("running", "浏览网页中") }
            if kind.contains("research") { return ("reading", "查阅资料") }
            return ("running", "派发小精灵")
        }
        for (pattern, state, label) in [
            ("search_web", "reading", "联网查阅"),
            ("web_search", "reading", "联网查阅"),
            ("marketplace", "reading", "逛插件市场"),
            ("swarm_wait", "thinking", "整理思路中..."),
            ("update_focus", "thinking", "整理思路中..."),
            ("update_steps", "thinking", "翻看清单"),
            ("manage_task", "thinking", "翻看清单"),
            ("manage_subagents", "thinking", "翻看清单"),
            ("list", "reading", "翻看清单"),
            ("read", "reading", "翻阅文件"),
            ("view_file", "reading", "翻阅文件"),
            ("view_image", "reading", "查阅资料"),
            ("search", "reading", "翻阅文件"),
            ("grep", "reading", "翻阅文件"),
            ("find", "reading", "翻阅文件"),
            ("image", "coding", "绘制插画中"),
            ("schedule", "coding", "安排定时任务"),
            ("write", "coding", "打包代码礼物"),
            ("edit", "coding", "打包代码礼物"),
            ("patch", "coding", "打包代码礼物"),
            ("replace_file", "coding", "打包代码礼物"),
            ("create", "coding", "打包代码礼物"),
            ("notebook", "coding", "打包代码礼物"),
            ("send_message", "running", "派发小精灵"),
            ("post_message", "running", "派发小精灵"),
            ("swarm", "running", "派发小精灵"),
            ("run_workflow", "running", "派发小精灵"),
            ("browser", "running", "浏览网页中"),
            ("mcp", "running", "调用外部工具"),
            ("ask_question", "idle", "等你回复哦"),
        ] {
            if t.contains(pattern) { return (state, label) }
        }
        return ("running", "忙碌施工中")
    }

    static func classifyCodexTool(_ toolName: String, command: String = "") -> (String, String) {
        let tool = toolName.lowercased()
        switch tool {
        case "apply_patch", "edit", "write": return ("coding", "编辑代码")
        case "request_user_input": return ("idle", "等待回复")
        case "spawn_agent", "agent": return ("running", "分派子任务")
        case "write_stdin": return ("running", "执行命令")
        case "automation_update": return ("coding", "安排定时任务")
        case "open_in_codex": return ("reading", "查阅文件")
        case "codex_apps_client_time_context": return ("reading", "翻看清单")
        case "bash", "exec_command", "shell", "powershell", "cmd": return classifyShellCommand(command)
        default:
            if ["read", "list", "search", "view_image"].contains(where: tool.contains) { return ("reading", "查阅资料") }
            if tool.contains("image") { return ("coding", "绘制插画中") }
            return ("running", "调用工具")
        }
    }
}
