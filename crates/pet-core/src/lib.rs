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

pub fn ag_tool(tool: &str) -> (&'static str, &'static str) {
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

pub fn codex_tool(tool: &str, command: &str) -> (&'static str, &'static str) {
    match tool {
        "apply_patch" | "edit" | "write" => ("coding", "编辑代码"),
        "request_user_input" => ("idle", "等待回复"),
        "spawn_agent" | "agent" => ("running", "分派子任务"),
        "bash" | "exec_command" | "shell" | "powershell" | "cmd" => {
            let first = command
                .split_whitespace()
                .next()
                .unwrap_or("")
                .rsplit(['/', '\\'])
                .next()
                .unwrap_or("")
                .to_ascii_lowercase();
            match first.trim_matches(['"', '\'']).trim_end_matches(".exe") {
                "cat" | "ls" | "rg" | "grep" | "find" | "head" | "tail" | "wc" | "pwd" | "stat"
                | "less" | "dir" | "type" | "get-content" | "get-childitem" | "select-string"
                | "findstr" => ("reading", "查阅文件"),
                _ => ("running", "执行命令"),
            }
        }
        _ if ["read", "list", "search", "view_image"]
            .iter()
            .any(|s| tool.contains(s)) =>
        {
            ("reading", "查阅资料")
        }
        _ => ("running", "调用工具"),
    }
}
