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

func mapToolToStateAndLabel(_ toolName: String, args: [String: Any]? = nil) -> (String, String) {
    let command = (args?["CommandLine"] as? String) ?? (args?["command"] as? String) ?? (args?["cmd"] as? String) ?? ""
    let subagent = (args?["TypeName"] as? String) ?? (args?["type_name"] as? String) ?? ""
    return SantaEvent.classifyAGTool(toolName, command: command, subagent: subagent)
}

let rawData = FileHandle.standardInput.readDataToEndOfFile()
var eventName = ""
var state = "thinking"
var label = "准备出发"
var toolName = ""

if let obj = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any] {
    eventName = (obj["hookEventName"] as? String) ?? ""
    var publishEvent = true

    switch eventName {
    case "SessionStart":
        state = "thinking"
        label = "新任务开始啦"

    case "PermissionRequest":
        state = "idle"
        label = "等待授权"

    case "Interrupt":
        state = "idle"
        label = "已中断"

    case "PreInvocation":
        let invNum = (obj["invocationNum"] as? Int) ?? 0
        state = "thinking"
        label = invNum == 0 ? "认真思考中..." : "整理思路中..."

    case "PreToolUse":
        if let tc = obj["toolCall"] as? [String: Any],
           let name = tc["name"] as? String {
            toolName = name
            let mapped = mapToolToStateAndLabel(name, args: tc["args"] as? [String: Any])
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
        let err = ((obj["error"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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
        publishEvent = false
    }

    if publishEvent {
        let workspace = (obj["workspacePaths"] as? [String])?.first ?? obj["cwd"] as? String
        let session = SantaEvent.identifier(obj["conversationId"] as? String)
        let snapshot = SantaEvent(state: state, label: label, event: eventName, updatedAt: Date().timeIntervalSince1970,
                                  session: session, project: SantaEvent.projectName(workspace),
                                  client: hookClient(codex: false, session: session))
        try? publish(snapshot, file: "state.json")
    }
}

emitResponse(for: eventName)
