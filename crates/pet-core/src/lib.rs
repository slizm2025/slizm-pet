use serde::{Deserialize, Serialize};
use std::{
    path::Path,
    time::{SystemTime, UNIX_EPOCH},
};

pub mod files;
#[cfg(feature = "monitor")]
pub mod monitor;
pub mod native_hook;
#[cfg(feature = "monitor")]
pub mod sessions;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Client {
    Desktop,
    Cli,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum Product {
    Antigravity,
    Codex,
}

impl Product {
    pub fn snapshot(self) -> &'static str {
        match self {
            Self::Antigravity => "state.json",
            Self::Codex => "codex.json",
        }
    }
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Event {
    pub state: String,
    #[serde(default)]
    pub label: String,
    #[serde(default)]
    pub event: String,
    pub updated_at: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub session: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub project: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub turn: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub client: Option<Client>,
}

pub fn now() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs_f64()
}

pub fn identifier(s: &str) -> Option<String> {
    ((1..=100).contains(&s.len())
        && s.bytes()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'-' | b'_')))
    .then(|| s.to_ascii_lowercase())
}

pub fn project(path: &str) -> Option<String> {
    let leaf = path
        .trim_end_matches(['/', '\\'])
        .rsplit(['/', '\\'])
        .next()?;
    if matches!(leaf, "" | "." | "..") || leaf.ends_with(':') || leaf.chars().any(char::is_control)
    {
        return None;
    }
    Some(leaf.chars().take(64).collect())
}

pub fn antigravity(root: &Path, id: &str) -> Option<Client> {
    let id = identifier(id)?;
    let exists = |name: &str| {
        let dir = root.join(name);
        dir.join(format!("conversations/{id}.db")).is_file() || dir.join("brain").join(&id).is_dir()
    };
    match (
        exists("antigravity-cli"),
        exists("antigravity") || exists("antigravity-ide"),
    ) {
        (true, false) => Some(Client::Cli),
        (false, true) => Some(Client::Desktop),
        _ => None,
    }
}

fn unwrap_shell_command(command: &str) -> &str {
    let mut rest = command.trim();
    for _ in 0..8 {
        let lower = rest.to_ascii_lowercase();
        if let Some(after) = ["&&", ";"]
            .iter()
            .filter_map(|sep| rest.find(sep).map(|idx| (idx, sep.len())))
            .min_by_key(|(idx, _)| *idx)
            .and_then(|(idx, len)| {
                let prefix = rest[..idx].trim_start();
                let head = prefix
                    .split_whitespace()
                    .next()
                    .unwrap_or("")
                    .rsplit(['/', '\\'])
                    .next()
                    .unwrap_or("")
                    .trim_matches(['"', '\''])
                    .to_ascii_lowercase();
                matches!(head.as_str(), "cd" | "export" | "source" | "." | "set" | "ulimit")
                    .then(|| rest[idx + len..].trim_start())
            })
        {
            rest = after;
            continue;
        }
        if lower.starts_with("env ") || lower.starts_with("env\t") {
            let mut slice = rest[3..].trim_start();
            while let Some(tok) = slice.split_whitespace().next() {
                if tok.starts_with('-') || tok.contains('=') {
                    slice = slice[tok.len()..].trim_start();
                } else {
                    break;
                }
            }
            if !slice.is_empty() && slice.len() < rest.len() {
                rest = slice;
                continue;
            }
        }
        if let Some(tok) = rest.split_whitespace().next() {
            if let Some((k, _)) = tok.split_once('=') {
                if !k.is_empty()
                    && k.bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b == b'_')
                {
                    let next = rest[tok.len()..].trim_start();
                    if !next.is_empty() {
                        rest = next;
                        continue;
                    }
                }
            }
        }
        break;
    }
    rest
}

pub fn shell_command(command: &str) -> (&'static str, &'static str) {
    let trimmed = unwrap_shell_command(command);
    let mut tokens = trimmed.split_whitespace();
    let first = tokens
        .next()
        .unwrap_or("")
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or("")
        .to_ascii_lowercase();
    match first.trim_matches(['"', '\'']).trim_end_matches(".exe") {
        "apply_patch" => ("coding", "编辑代码"),
        "sed" => {
            let in_place = tokens.take(4).any(|arg| {
                arg == "-i" || arg.starts_with("-i") || arg.starts_with("--in-place")
            });
            if in_place {
                ("coding", "编辑代码")
            } else {
                ("reading", "查阅文件")
            }
        }
        "git" => {
            let mut sub = tokens.next().unwrap_or("");
            while matches!(sub, "-C" | "-c" | "--git-dir" | "--work-tree") {
                let _ = tokens.next();
                sub = tokens.next().unwrap_or("");
            }
            match sub {
                "status" | "diff" | "log" | "show" | "branch" | "ls-files" | "rev-parse"
                | "blame" | "grep" | "reflog" | "remote" | "ls-remote" => ("reading", "查阅文件"),
                _ => ("running", "执行命令"),
            }
        }
        "defaults" => match tokens.next().unwrap_or("") {
            "read" | "find" | "domains" => ("reading", "查阅文件"),
            _ => ("running", "执行命令"),
        },
        "cat" | "ls" | "rg" | "grep" | "find" | "fd" | "head" | "tail" | "wc" | "pwd" | "stat"
        | "less" | "nl" | "file" | "tree" | "which" | "diff" | "ps" | "pgrep" | "plutil"
        | "shasum" | "dir" | "type" | "get-content" | "get-childitem" | "select-string"
        | "findstr" => ("reading", "查阅文件"),
        _ => ("running", "执行命令"),
    }
}

pub fn ag_tool(tool: &str) -> (&'static str, &'static str) {
    ag_tool_with_args(tool, "", "")
}

pub fn ag_tool_with_args(tool: &str, command: &str, subagent: &str) -> (&'static str, &'static str) {
    let tool = tool.to_ascii_lowercase();
    if tool.contains("run_command") {
        if !command.trim().is_empty() {
            let (state, label) = shell_command(command);
            if state != "running" {
                return (state, label);
            }
        }
        return ("running", "执行终端命令");
    }
    if tool.contains("invoke_subagent") {
        let kind = subagent.trim().trim_matches('"').to_ascii_lowercase();
        if kind.contains("image") {
            return ("coding", "绘制插画中");
        }
        if kind.contains("browser") {
            return ("running", "浏览网页中");
        }
        if kind.contains("research") {
            return ("reading", "查阅资料");
        }
        return ("running", "派发小精灵");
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
        if tool.contains(pattern) {
            return (state, label);
        }
    }
    ("running", "忙碌施工中")
}

pub fn codex_tool(tool: &str, command: &str) -> (&'static str, &'static str) {
    let tool = tool.to_ascii_lowercase();
    match tool.as_str() {
        "apply_patch" | "edit" | "write" => ("coding", "编辑代码"),
        "request_user_input" => ("idle", "等待回复"),
        "spawn_agent" | "agent" => ("running", "分派子任务"),
        "write_stdin" => ("running", "执行命令"),
        "automation_update" => ("coding", "安排定时任务"),
        "open_in_codex" => ("reading", "查阅文件"),
        "codex_apps_client_time_context" => ("reading", "翻看清单"),
        "bash" | "exec_command" | "shell" | "powershell" | "cmd" => shell_command(command),
        _ if ["read", "list", "search", "view_image"]
            .iter()
            .any(|s| tool.contains(s)) =>
        {
            ("reading", "查阅资料")
        }
        _ if tool.contains("image") => ("coding", "绘制插画中"),
        _ => ("running", "调用工具"),
    }
}
