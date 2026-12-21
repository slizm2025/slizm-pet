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

fn ag_tool(tool: &str) -> (&'static str, &'static str) {
    for (pattern, state, label) in [
        ("search_web", "reading", "联网查阅"),
        ("marketplace", "reading", "逛插件市场"),
        ("list", "reading", "翻看清单"),
        ("read", "reading", "翻阅文件"),
        ("search", "reading", "翻阅文件"),
        ("grep", "reading", "翻阅文件"),
        ("find", "reading", "翻阅文件"),
        ("write", "coding", "打包代码礼物"),
        ("edit", "coding", "打包代码礼物"),
        ("patch", "coding", "打包代码礼物"),
        ("create", "coding", "打包代码礼物"),
        ("notebook", "coding", "打包代码礼物"),
        ("run_command", "running", "执行终端命令"),
        ("invoke_subagent", "running", "派发小精灵"),
        ("swarm", "running", "派发小精灵"),
        ("run_workflow", "running", "派发小精灵"),
        ("browser", "running", "浏览网页中"),
        ("mcp", "running", "调用外部工具"),
        ("ask_question", "idle", "等你回复哦"),
        ("image", "coding", "绘制插画中"),
        ("schedule", "coding", "安排定时任务"),
    ] {
        if tool.contains(pattern) {
            return (state, label);
        }
    }
    ("running", "忙碌施工中")
}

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
        (false, "PreInvocation") => (
            "thinking",
            if v["invocationNum"].as_i64().unwrap_or_default() == 0 {
                "认真思考中..."
            } else {
                "整理思路中..."
            },
        ),
        (false, "PreToolUse") => ag_tool(
            &v["toolCall"]["name"]
                .as_str()
                .unwrap_or_default()
                .to_ascii_lowercase(),
        ),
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
    Some(Event {
        state: state.into(),
        label: label.into(),
        event: name.into(),
        updated_at: pet_core::now(),
        session,
        project: cwd.and_then(project),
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
