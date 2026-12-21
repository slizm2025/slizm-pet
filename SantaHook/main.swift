import Foundation

// Reads an Antigravity lifecycle hook payload from stdin, writes a minimal
// privacy-safe status snapshot to ~/.gemini/santa-pet/state.json atomically,
// and emits the exact strict protojson response expected on stdout.

func emitResponse(for event: String) {
    let response: String
    switch event {
    case "PreToolUse":
        response = "{\"decision\":\"allow\"}"
    case "Stop":
        response = "{\"decision\":\"stop\"}"
    default:
        response = "{}"
    }
    if let data = (response + "\n").data(using: .utf8) {
        FileHandle.standardOutput.write(data)
    }
}

func mapToolToStateAndLabel(_ toolName: String) -> (String, String) {
    let t = toolName.lowercased()
    if t.contains("read") || t.contains("list") || t.contains("search") || t.contains("grep") || t.contains("find") {
        if t.contains("search_web") { return ("reading", "联网查阅") }
        if t.contains("marketplace") { return ("reading", "逛插件市场") }
        if t.contains("list") { return ("reading", "翻看清单") }
        return ("reading", "翻阅文件")
    }
    if t.contains("write") || t.contains("edit") || t.contains("patch") || t.contains("create") || t.contains("notebook") {
        return ("coding", "打包代码礼物")
    }
    if t.contains("run_command") {
        return ("running", "执行终端命令")
    }
    if t.contains("invoke_subagent") || t.contains("swarm") || t.contains("run_workflow") {
        return ("running", "派发小精灵")
    }
    if t.contains("browser") {
        return ("running", "浏览网页中")
    }
    if t.contains("mcp") {
        return ("running", "调用外部工具")
    }
    if t.contains("ask_question") {
        return ("idle", "等你回复哦")
    }
    if t.contains("image") {
        return ("coding", "绘制插画中")
    }
    if t.contains("schedule") {
        return ("coding", "安排定时任务")
    }
    return ("running", "忙碌施工中")
}

let rawData = FileHandle.standardInput.readDataToEndOfFile()
var eventName = ""
var state = "thinking"
var label = "准备出发"
var toolName = ""

if let obj = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any] {
    eventName = (obj["hookEventName"] as? String) ?? ""

    switch eventName {
    case "SessionStart":
        state = "thinking"
        label = "新任务开始啦"

    case "PreInvocation":
        let invNum = (obj["invocationNum"] as? Int) ?? 0
        state = "thinking"
        label = invNum == 0 ? "认真思考中..." : "整理思路中..."

    case "PreToolUse":
        if let tc = obj["toolCall"] as? [String: Any],
           let name = tc["name"] as? String {
            toolName = name
            let mapped = mapToolToStateAndLabel(name)
            state = mapped.0
            label = mapped.1
        } else {
            state = "running"
            label = "施展魔法中"
        }

    case "PostToolUse":
        if let tc = obj["toolCall"] as? [String: Any],
           let name = tc["name"] as? String {
            toolName = name
        }
        if let err = obj["error"] as? String, !err.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state = "oops"
            label = "咦，有点小状况"
        } else {
            state = "thinking"
            label = "步骤完成，继续~"
        }

    case "PostInvocation":
        state = "thinking"
        label = "检查进度中..."

    case "Stop":
        let reason = (obj["terminationReason"] as? String) ?? ""
        let err = (obj["error"] as? String) ?? ""
        if reason == "ERROR" || !err.isEmpty {
            state = "oops"
            label = "任务遇到错误啦"
        } else if reason == "USER_CANCELED" {
            state = "idle"
            label = "已暂停，喝口可可"
        } else {
            state = "celebrate"
            label = "搞定！节日快乐 ✦"
        }

    default:
        state = "thinking"
        label = "工作中..."
    }

    let workspace = (obj["workspacePaths"] as? [String])?.first ?? obj["cwd"] as? String
    let session = SantaEvent.identifier(obj["conversationId"] as? String)
    let snapshot = SantaEvent(state: state, label: label, event: eventName, updatedAt: Date().timeIntervalSince1970,
                              session: session, project: SantaEvent.projectName(workspace),
                              client: hookClient(codex: false, session: session))
    try? publish(snapshot, file: "state.json")
}

emitResponse(for: eventName)
