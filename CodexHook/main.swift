import Foundation

// A Codex observer must never return Antigravity's allow/stop decisions.
// Decode only the fields used for classification; never persist raw input.
struct Event: Decodable {
    struct ToolInput: Decodable { let command: String? }
    struct Response: Decodable {
        let exit_code: Int?
        let exitCode: Int?
        let isError: Bool?
        let is_error: Bool?
        let success: Bool?
    }
    let name: String
    let session: String?
    let project: String?
    let turn: String?
    let tool: String
    let command: String?
    let failed: Bool

    enum Keys: String, CodingKey { case hook_event_name, tool_name, tool_input, tool_response, session_id, cwd, turn_id }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = try c.decode(String.self, forKey: .hook_event_name)
        session = SantaEvent.identifier(try? c.decode(String.self, forKey: .session_id))
        project = SantaEvent.projectName(try? c.decode(String.self, forKey: .cwd))
        turn = SantaEvent.identifier(try? c.decode(String.self, forKey: .turn_id))
        tool = (try? c.decode(String.self, forKey: .tool_name))?.lowercased() ?? ""
        command = try? c.decode(ToolInput.self, forKey: .tool_input).command
        let r = try? c.decode(Response.self, forKey: .tool_response)
        failed = (r?.exit_code ?? r?.exitCode ?? 0) != 0 || r?.isError == true || r?.is_error == true || r?.success == false
    }

    var status: (String, String)? {
        switch name {
        case "UserPromptSubmit": return ("thinking", "思考中")
        case "PermissionRequest": return ("idle", "等待授权")
        case "PreToolUse":
            switch tool {
            case "bash", "exec_command", "shell":
                let first = command?.split(whereSeparator: { $0.isWhitespace }).first?.split(separator: "/").last
                if let first, ["cat", "ls", "rg", "grep", "find", "head", "tail", "wc", "pwd", "stat", "less"].contains(String(first)) {
                    return ("reading", "查阅文件")
                }
                return ("running", "执行命令")
            case "apply_patch", "edit", "write": return ("coding", "编辑代码")
            case "request_user_input": return ("idle", "等待回复")
            case "spawn_agent", "agent": return ("running", "分派子任务")
            default:
                if ["read", "list", "search", "view_image"].contains(where: tool.contains) { return ("reading", "查阅资料") }
                return ("running", "调用工具")
            }
        case "PostToolUse": return failed ? ("oops", "工具出错") : ("thinking", "整理结果")
        case "Stop": return ("celebrate", "本轮结束")
        case "Interrupt": return ("idle", "已中断")
        default: return nil
        }
    }
}

func observe() throws {
    let event = try JSONDecoder().decode(Event.self, from: FileHandle.standardInput.readDataToEndOfFile())
    guard let (state, label) = event.status else { return }
    try publish(SantaEvent(state: state, label: label, event: event.name, updatedAt: Date().timeIntervalSince1970,
                           session: event.session, project: event.project, turn: event.turn,
                           client: hookClient(codex: true, session: event.session)), file: "codex.json")
}

// A failed status update must not change the outcome of an agent action.
try? observe()
