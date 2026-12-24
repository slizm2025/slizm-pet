mod ancestry;
use pet_core::{files::*, identifier, project, Client, Event, Product};
use serde_json::Value;
use std::{
    env,
    fs::OpenOptions,
    io::{self, Read, Write},
    path::Path,
};

fn publish(dir: &Path, product: Product, event: &Event) -> io::Result<()> {
    private_dir(dir)?;
    let path = dir.join(product.snapshot());
    let log = path.with_extension("json.events");
    let mut bytes = serde_json::to_vec(event)?;
    bytes.push(b'\n');
    // Same lock path as the Swift hooks. Serialize rotation, append and snapshot publication.
    let lock = regular(
        &log.with_extension("events.lock"),
        OpenOptions::new().create(true).read(true).write(true),
    )?;
    for attempt in 0..=60 {
        match lock.try_lock() {
            Ok(()) => break,
            Err(std::fs::TryLockError::WouldBlock) if attempt < 60 => {
                std::thread::sleep(std::time::Duration::from_millis(2))
            }
            Err(e) => return Err(e.into()),
        }
    }
    if log
        .symlink_metadata()
        .is_ok_and(|m| m.is_file() && m.len() >= 256 * 1024)
    {
        replace(&log, &log.with_extension("events.previous"))?;
    }
    let mut journal = regular(&log, OpenOptions::new().create(true).append(true))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        if journal.metadata()?.permissions().mode() & 0o077 != 0 {
            journal.set_permissions(std::fs::Permissions::from_mode(0o600))?;
        }
    }
    journal.write_all(&bytes)?;
    atomic_write(&path, &bytes)
}

use pet_core::ag_tool_with_args;

fn parse(v: &Value, product: Product, root: &Path, name: &str) -> Option<Event> {
    let codex = product == Product::Codex;
    let error = || v["error"].as_str().is_some_and(|s| !s.trim().is_empty());
    let (state, label) = match (codex, name) {
        (true, "UserPromptSubmit") => ("thinking", "思考中"),
        (true, "PermissionRequest") => ("idle", "等待授权"),
        (true, "PreToolUse") => pet_core::codex_tool(
            &v["tool_name"]
                .as_str()
                .unwrap_or_default()
                .to_ascii_lowercase(),
            v["tool_input"]["command"]
                .as_str()
                .or(v["tool_input"]["cmd"].as_str())
                .unwrap_or_default(),
        ),
        (true, "PostToolUse") => {
            let r = &v["tool_response"];
            if r["isError"] == true
                || r["is_error"] == true
                || r["success"] == false
                || r["exit_code"]
                    .as_i64()
                    .or(r["exitCode"].as_i64())
                    .unwrap_or_default()
                    != 0
            {
                ("oops", "工具出错")
            } else {
                ("thinking", "整理结果")
            }
        }
        (true, "Stop") => ("celebrate", "本轮结束"),
        (true, "Interrupt") => ("idle", "已中断"),
        (false, "SessionStart") => ("thinking", "新任务开始啦"),
        (false, "PermissionRequest") => ("idle", "等待授权"),
        (false, "Interrupt") => ("idle", "已中断"),
        (false, "PreInvocation") => (
            "thinking",
            if v["invocationNum"].as_i64().unwrap_or_default() == 0 {
                "认真思考中..."
            } else {
                "整理思路中..."
            },
        ),
        (false, "PreToolUse") => {
            let args = &v["toolCall"]["args"];
            let command = args["CommandLine"]
                .as_str()
                .or(args["command"].as_str())
                .or(args["cmd"].as_str())
                .unwrap_or_default();
            let subagent = args["TypeName"]
                .as_str()
                .or(args["type_name"].as_str())
                .unwrap_or_default();
            ag_tool_with_args(
                v["toolCall"]["name"].as_str().unwrap_or_default(),
                command,
                subagent,
            )
        }
        (false, "PostToolUse") if error() => ("oops", "咦，有点小状况"),
        (false, "PostToolUse") => ("thinking", "步骤完成，继续~"),
        (false, "PostInvocation") => ("thinking", "检查进度中..."),
        (false, "Stop") if error() || v["terminationReason"] == "ERROR" => {
            ("oops", "任务遇到错误啦")
        }
        (false, "Stop") if v["terminationReason"] == "USER_CANCELED" => {
            ("idle", "已暂停，喝口可可")
        }
        (false, "Stop") => ("celebrate", "搞定！节日快乐 ✦"),
        _ => return None,
    };
    let session = v[if codex {
        "session_id"
    } else {
        "conversationId"
    }]
    .as_str()
    .and_then(identifier);
    let client = match env::var("SLIZMPET_CLIENT").as_deref() {
        Ok("desktop") => Some(Client::Desktop),
        Ok("cli") => Some(Client::Cli),
        _ => session
            .as_deref()
            .filter(|_| !codex)
            .and_then(|id| pet_core::antigravity(root, id))
            .or_else(|| ancestry::detect(product)),
    };
    let cwd = if codex {
        None
    } else {
        v["workspacePaths"][0].as_str()
    }
    .or(v["cwd"].as_str());
    let project_name = cwd.and_then(project);
    if codex {
        let obj = v.as_object();
        // Skip Codex Desktop ephemeral background threads (e.g. Ambient Suggestions) that have
        // no persisted rollout or valid workspace directory and cannot be opened in the UI.
        let has_empty_transcript = obj
            .and_then(|m| m.get("transcript_path"))
            .is_some_and(|t| t.as_str().is_none_or(|s| s.trim().is_empty()));
        let has_empty_cwd = obj
            .and_then(|m| m.get("cwd"))
            .is_some_and(|_| project_name.is_none());
        let internal_cwd = cwd.is_some_and(|path| {
            let norm = path.replace('\\', "/").to_ascii_lowercase();
            norm.contains("/.codex/ambient-suggestions") || norm.contains("/.codex/.tmp")
        });
        if internal_cwd || (client != Some(Client::Cli) && (has_empty_transcript || has_empty_cwd))
        {
            return None;
        }
    }
    Some(Event {
        state: state.into(),
        label: label.into(),
        event: name.into(),
        updated_at: pet_core::now(),
        session,
        project: project_name,
        turn: v["turn_id"].as_str().and_then(identifier),
        client,
    })
}

pub fn observe(product: Product) {
    let mut data = Vec::new();
    let _ = io::stdin()
        .lock()
        .take(16 * 1024 * 1024)
        .read_to_end(&mut data);
    let v = serde_json::from_slice::<Value>(&data).unwrap_or_default();
    let name = v[if product == Product::Codex {
        "hook_event_name"
    } else {
        "hookEventName"
    }]
    .as_str()
    .unwrap_or_default();
    #[cfg(feature = "isolated")]
    let paths = env::var_os("SANTA_TEST_DIR")
        .map(|s| (std::path::PathBuf::from(&s), std::path::PathBuf::from(s)));
    #[cfg(not(feature = "isolated"))]
    let paths = env::home_dir().map(|home| {
        let root = home.join(".gemini");
        let dir = root.join("santa-pet");
        (root, dir)
    });
    if let Some((root, dir)) = paths {
        if let Some(event) = parse(&v, product, &root, name) {
            let _ = publish(&dir, product, &event);
        }
    }
    if product == Product::Antigravity {
        let response = match name {
            "PreToolUse" => r#"{"decision":"allow"}"#,
            "Stop" => r#"{"decision":"stop"}"#,
            _ => "{}",
        };
        let _ = writeln!(io::stdout(), "{response}");
    }
}
