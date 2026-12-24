import Foundation

// A Codex observer must never return Antigravity's allow/stop decisions.
// Decode only the fields used for classification; never persist raw input.
struct Event: Decodable {
    struct ToolInput: Decodable { let command: String?; let cmd: String? }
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
    let hasEmptyTranscript: Bool
    let hasEmptyCwd: Bool
    let isInternalCwd: Bool

    enum Keys: String, CodingKey { case hook_event_name, tool_name, tool_input, tool_response, session_id, cwd, turn_id, transcript_path }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = try c.decode(String.self, forKey: .hook_event_name)
        session = SantaEvent.identifier(try? c.decode(String.self, forKey: .session_id))
        let rawCwd = try? c.decodeIfPresent(String.self, forKey: .cwd)
        project = SantaEvent.projectName(rawCwd)
        turn = SantaEvent.identifier(try? c.decode(String.self, forKey: .turn_id))
        tool = (try? c.decode(String.self, forKey: .tool_name))?.lowercased() ?? ""
        let input = try? c.decode(ToolInput.self, forKey: .tool_input)
        command = input?.command ?? input?.cmd
        let r = try? c.decode(Response.self, forKey: .tool_response)
        failed = (r?.exit_code ?? r?.exitCode ?? 0) != 0 || r?.isError == true || r?.is_error == true || r?.success == false
        let transcript = try? c.decodeIfPresent(String.self, forKey: .transcript_path)
        hasEmptyTranscript = c.contains(.transcript_path) && (transcript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        hasEmptyCwd = c.contains(.cwd) && project == nil
        isInternalCwd = rawCwd.map {
            let norm = $0.replacingOccurrences(of: "\\", with: "/").lowercased()
            return norm.contains("/.codex/ambient-suggestions") || norm.contains("/.codex/.tmp")
        } ?? false
    }

    var status: (String, String)? {
        switch name {
        case "UserPromptSubmit": return ("thinking", "思考中")
        case "PermissionRequest": return ("idle", "等待授权")
        case "PreToolUse":
            return SantaEvent.classifyCodexTool(tool, command: command ?? "")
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
    let client = hookClient(codex: true, session: event.session)
    // Skip Codex Desktop ephemeral background threads (e.g. Ambient Suggestions) that have
    // no persisted rollout or valid workspace directory and cannot be opened in the UI.
    if event.isInternalCwd || (client != .cli && (event.hasEmptyTranscript || event.hasEmptyCwd)) {
        return
    }
    try publish(SantaEvent(state: state, label: label, event: event.name, updatedAt: Date().timeIntervalSince1970,
                           session: event.session, project: event.project, turn: event.turn,
                           client: client), file: "codex.json")
}

// A failed status update must not change the outcome of an agent action.
try? observe()
