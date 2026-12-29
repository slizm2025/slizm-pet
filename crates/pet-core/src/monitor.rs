use crate::{
    files::regular,
    identifier, project,
    sessions::{Store, View},
    Client, Event, Product,
};
use chrono::{DateTime, Local};
use serde::Deserialize;
use std::{
    collections::HashMap,
    fs::{self, File, OpenOptions},
    io::{self, Read, Seek, SeekFrom},
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

#[cfg(unix)]
#[derive(Clone, Copy, PartialEq, Eq)]
struct FileId(u64, u64);

#[cfg(unix)]
fn file_id(file: &File) -> io::Result<(FileId, u64)> {
    use std::os::unix::fs::MetadataExt;
    let meta = file.metadata()?;
    Ok((FileId(meta.dev(), meta.ino()), meta.len()))
}

#[cfg(windows)]
#[derive(Clone, Copy, PartialEq, Eq)]
struct FileId(u32, u32, u32);

#[cfg(windows)]
fn file_id(file: &File) -> io::Result<(FileId, u64)> {
    use std::os::windows::io::AsRawHandle;
    use windows_sys::Win32::Storage::FileSystem::{
        GetFileInformationByHandle, BY_HANDLE_FILE_INFORMATION,
    };
    let mut info: BY_HANDLE_FILE_INFORMATION = unsafe { std::mem::zeroed() };
    if unsafe { GetFileInformationByHandle(file.as_raw_handle(), &mut info) } == 0 {
        return Err(io::Error::last_os_error());
    }
    let size = (u64::from(info.nFileSizeHigh) << 32) | u64::from(info.nFileSizeLow);
    Ok((
        FileId(
            info.dwVolumeSerialNumber,
            info.nFileIndexHigh,
            info.nFileIndexLow,
        ),
        size,
    ))
}

#[derive(Clone, Copy, Default)]
struct Tail {
    file: Option<FileId>,
    offset: u64,
    observed: u64,
}

impl Tail {
    // Store only the file identity so the handle closes immediately after reading.
    // Holding a handle open across polls blocks Windows log rotation on MoveFileExW.
    fn read(
        &mut self,
        path: &Path,
        limit: u64,
        header: bool,
        rotated: Option<Self>,
    ) -> io::Result<(Option<Vec<u8>>, Vec<u8>)> {
        let mut f = regular(path, OpenOptions::new().read(true))?;
        let (id, size) = file_id(&f)?;
        // A rename preserves file identity. Resume at the last complete line,
        // including any bytes appended between the last poll and rotation.
        if let Some(previous) = rotated.filter(|t| t.file == Some(id) && self.file != Some(id)) {
            *self = previous;
        }
        if self.file == Some(id) && self.observed == size {
            return Ok((None, vec![]));
        }
        let reset = self.file != Some(id) || size < self.observed;
        let offset = if reset { 0 } else { self.offset };
        let first = if offset == 0 && header {
            // Small rollouts already contain session_meta in the returned lines.
            let mut buf = vec![];
            if size > limit {
                buf.resize(65536, 0);
                f.read_exact(&mut buf)?;
                buf.truncate(buf.iter().position(|b| *b == b'\n').unwrap_or(0));
            }
            Some(buf)
        } else {
            None
        };
        let start = offset.max(size.saturating_sub(limit));
        let mut bytes = vec![];
        if size > start {
            let skip = start > offset;
            f.seek(SeekFrom::Start(start - u64::from(skip)))?;
            bytes.resize((size - start + u64::from(skip)) as usize, 0);
            f.read_exact(&mut bytes)?;
            let mut found_newline = !skip;
            if skip {
                if let Some(i) = bytes.iter().position(|b| *b == b'\n') {
                    found_newline = true;
                    bytes.drain(..i + 1);
                } else {
                    bytes.clear();
                }
            }
            let partial =
                bytes.len() - bytes.iter().rposition(|b| *b == b'\n').map_or(0, |i| i + 1);
            bytes.truncate(bytes.len() - partial);
            // Hold offset only when skipping inside an incomplete oversized line with no newline yet.
            self.offset = if !found_newline {
                offset
            } else {
                size - partial as u64
            };
        } else {
            self.offset = offset;
        }
        self.file = Some(id);
        self.observed = size;
        Ok((first, bytes))
    }
}

#[test]
fn rotation_reads_only_the_unconsumed_suffix() {
    use std::io::Write;
    let tmp = tempfile::tempdir().unwrap();
    let current = tmp.path().join("codex.json.events");
    let previous = tmp.path().join("codex.json.events.previous");
    let mut tail = Tail::default();
    let mut rotated = Tail::default();
    let mut file = File::create(&current).unwrap();
    file.write_all(b"event\n".repeat(1214).as_slice()).unwrap();
    file.write_all(b"la").unwrap();
    let read = |t: &mut Tail, path: &Path, prior| t.read(path, 300 * 1024, false, prior).unwrap().1;
    assert_eq!(read(&mut tail, &current, None).len(), 1214 * 6);
    assert!(read(&mut tail, &current, None).is_empty());
    file.write_all(b"te\n").unwrap();
    drop(file);
    fs::rename(&current, &previous).unwrap();
    fs::write(&current, "new\n").unwrap();
    assert_eq!(read(&mut rotated, &previous, Some(tail)), b"late\n");
    assert_eq!(read(&mut tail, &current, None), b"new\n");
    assert!(read(&mut rotated, &previous, Some(tail)).is_empty());
}

#[derive(Deserialize)]
struct Row {
    #[serde(rename = "type")]
    kind: String,
    timestamp: Option<String>,
    payload: Payload,
}

#[derive(Deserialize)]
struct Payload {
    #[serde(rename = "type")]
    kind: Option<String>,
    cwd: Option<String>,
    turn_id: Option<String>,
    name: Option<String>,
    item: Option<CompletedItem>,
    role: Option<String>,
    phase: Option<String>,
    #[serde(default)]
    arguments: Option<serde_json::Value>,
    originator: Option<String>,
    #[serde(default, deserialize_with = "optional_source")]
    source: Option<String>,
}

// Codex Desktop emits these independently of function_call/output. Never
// deserialize changes, command text, stdout or stderr from completed items.
#[derive(Deserialize)]
struct CompletedItem {
    #[serde(rename = "type")]
    kind: String,
    status: Option<String>,
}

impl CompletedItem {
    fn activity(&self) -> Option<(&'static str, &'static str, &'static str)> {
        match (self.kind.as_str(), self.status.as_deref()) {
            ("FileChange", Some("completed")) => Some(("coding", "编辑代码", "PreToolUse")),
            ("CommandExecution" | "FileChange", Some("failed")) => {
                Some(("oops", "工具出错", "ToolError"))
            }
            _ => None,
        }
    }
}

fn optional_source<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<String>, D::Error> {
    Ok(serde_json::Value::deserialize(d)?
        .as_str()
        .map(str::to_ascii_lowercase))
}

#[derive(Default)]
struct Cursor {
    tail: Tail,
    project: Option<String>,
    turn: Option<String>,
    client: Option<Client>,
}
impl Cursor {
    fn metadata(&mut self, p: &Payload) {
        if let Some(s) = p.cwd.as_deref().and_then(project) {
            self.project = Some(s);
        }
        if let Some(s) = p.turn_id.as_deref().and_then(identifier) {
            self.turn = Some(s);
        }
        let origin = p.originator.as_deref().unwrap_or_default();
        if origin.eq_ignore_ascii_case("Codex Desktop") {
            self.client = Some(Client::Desktop);
        } else if origin.eq_ignore_ascii_case("codex_cli_rs")
            || matches!(p.source.as_deref(), Some("cli" | "exec"))
        {
            self.client = Some(Client::Cli);
        }
    }

    fn scan(&mut self, path: &Path, id: &str, now: f64) -> io::Result<Vec<Event>> {
        let (header, bytes) = self.tail.read(path, 256 * 1024, true, None)?;
        let initial = header.is_some();
        if let Some(header) = header {
            self.project = None;
            self.turn = None;
            self.client = None;
            if let Ok(row) = serde_json::from_slice::<Row>(&header) {
                if row.kind == "session_meta" {
                    self.metadata(&row.payload);
                }
            }
        }
        let mut batch = Vec::new();
        for line in bytes.split(|b| *b == b'\n').filter(|l| !l.is_empty()) {
            let Ok(row) = serde_json::from_slice::<Row>(line) else {
                continue;
            };
            let p = row.payload;
            if matches!(row.kind.as_str(), "turn_context" | "session_meta") {
                self.metadata(&p);
                continue;
            }
            let (state, label, event) =
                match (row.kind.as_str(), p.kind.as_deref().unwrap_or_default()) {
                    ("event_msg", "task_started" | "turn_started") => {
                        ("thinking", "思考中", "UserPromptSubmit")
                    }
                    ("event_msg", "task_complete" | "turn_complete") => {
                        ("celebrate", "本轮结束", "Stop")
                    }
                    ("event_msg", "turn_aborted") => ("idle", "已中断", "Interrupt"),
                    ("event_msg", "item_completed") => {
                        let Some(activity) = p.item.as_ref().and_then(CompletedItem::activity)
                        else {
                            continue;
                        };
                        activity
                    }
                    ("response_item", "reasoning") => ("thinking", "思考中", "PreInvocation"),
                    ("response_item", "message")
                        if p.role.as_deref() == Some("assistant")
                            && p.phase.as_deref() == Some("commentary") =>
                    {
                        ("thinking", "思考中", "PreInvocation")
                    }
                    ("response_item", "web_search_call") => ("reading", "查阅资料", "PreToolUse"),
                    ("response_item", "function_call" | "custom_tool_call") => {
                        let tool_name = p.name.as_deref().unwrap_or_default();
                        let command = extract_codex_command(tool_name, p.arguments.as_ref());
                        let (state, label) = crate::codex_tool(tool_name, &command);
                        (state, label, "PreToolUse")
                    }
                    ("response_item", "function_call_output" | "custom_tool_call_output") => {
                        ("thinking", "整理结果", "PostToolUse")
                    }
                    _ => continue,
                };
            let Some(time) = row
                .timestamp
                .and_then(|s| DateTime::parse_from_rfc3339(&s).ok())
            else {
                continue;
            };
            let updated_at = time.timestamp_micros() as f64 / 1e6;
            if !(-5.0..=360.).contains(&(now - updated_at)) {
                continue;
            }
            let turn = p.turn_id.as_deref().and_then(identifier);
            // A late terminal may belong to the previous turn. Forward its ID
            // for validation without relabelling subsequent unnumbered work.
            if event == "UserPromptSubmit"
                || (turn.is_some() && !matches!(event, "Stop" | "Interrupt"))
            {
                self.turn = turn.clone();
            }
            if initial {
                batch.clear();
            }
            batch.push(Event {
                state: state.into(),
                label: label.into(),
                event: event.into(),
                updated_at,
                session: Some(id.into()),
                project: self.project.clone(),
                turn: turn.or_else(|| self.turn.clone()),
                client: self.client,
            });
        }
        Ok(batch)
    }
}

#[derive(Default)]
pub struct Logs {
    cursors: HashMap<PathBuf, Cursor>,
}
impl Logs {
    pub fn scan(&mut self, root: &Path, now: f64) -> Vec<Event> {
        let Some(time) = DateTime::from_timestamp(now as i64, 0) else {
            return vec![];
        };
        let day = time.with_timezone(&Local).date_naive();
        let mut candidates = vec![];
        for date in [Some(day), day.pred_opt()].into_iter().flatten() {
            let folder = root.join(date.format("%Y/%m/%d").to_string());
            let Ok(entries) = fs::read_dir(folder) else {
                continue;
            };
            for entry in entries.flatten() {
                let path = entry.path();
                let Some(name) = path
                    .file_name()
                    .and_then(|s| s.to_str())
                    .and_then(|s| s.strip_prefix("rollout-"))
                    .and_then(|s| s.strip_suffix(".jsonl"))
                else {
                    continue;
                };
                let Some(id) = name
                    .get(name.len().saturating_sub(36)..)
                    .filter(|s| s.len() == 36)
                    .and_then(|s| uuid::Uuid::parse_str(s).ok())
                else {
                    continue;
                };
                let Ok(meta) = path.symlink_metadata() else {
                    continue;
                };
                let modified = meta.modified().unwrap_or(UNIX_EPOCH);
                let age = now
                    - modified
                        .duration_since(UNIX_EPOCH)
                        .unwrap_or_default()
                        .as_secs_f64();
                if meta.is_file() && age < 300. {
                    candidates.push((modified, path, id));
                }
            }
        }
        candidates.sort_unstable_by_key(|c| std::cmp::Reverse(c.0));
        let mut events = vec![];
        let mut next = HashMap::new();
        for (_, path, id) in candidates.into_iter().take(24) {
            let mut cursor = self.cursors.remove(&path).unwrap_or_default();
            if let Ok(batch) = cursor.scan(&path, &id.to_string(), now) {
                events.extend(batch);
            }
            next.insert(path, cursor);
        }
        self.cursors = next;
        events
    }
}

#[derive(Default)]
pub struct Monitor {
    ag: HashMap<PathBuf, Tail>,
    next_ag: f64,
    tails: HashMap<PathBuf, Tail>,
    snapshots: HashMap<PathBuf, (SystemTime, u64)>,
    store: Store,
    logs: Logs,
    next_scan: f64,
}
impl Monitor {
    fn scan_ag(&mut self, root: &Path, now: f64) -> bool {
        let mut candidates = vec![];
        for (folder, client) in [
            ("antigravity", Client::Desktop),
            ("antigravity-ide", Client::Desktop),
            ("antigravity-cli", Client::Cli),
        ] {
            let product_dir = root.join(folder);
            let brain = product_dir.join("brain");
            if brain.is_symlink() || product_dir.is_symlink() {
                continue;
            }
            let Ok(entries) = fs::read_dir(brain) else {
                continue;
            };
            for entry in entries.flatten() {
                let Some(id) = entry
                    .file_name()
                    .to_str()
                    .and_then(|s| uuid::Uuid::parse_str(s).ok())
                else {
                    continue;
                };
                let sys = entry.path().join(".system_generated");
                let logs = sys.join("logs");
                let path = logs.join("transcript.jsonl");
                let Ok(meta) = path.symlink_metadata() else {
                    continue;
                };
                let stamp = meta
                    .modified()
                    .unwrap_or(UNIX_EPOCH)
                    .duration_since(UNIX_EPOCH)
                    .unwrap_or_default();
                if meta.is_file()
                    && now - stamp.as_secs_f64() < 300.
                    && !entry.path().is_symlink()
                    && !sys.is_symlink()
                    && !logs.is_symlink()
                {
                    candidates.push((stamp, path, id, client));
                }
            }
        }
        candidates.sort_unstable_by_key(|row| std::cmp::Reverse(row.0));
        let mut next = HashMap::new();
        let mut incoming = false;
        for (_, path, id, client) in candidates.into_iter().take(24) {
            let mut tail = self.ag.remove(&path).unwrap_or_default();
            if let Ok((_, bytes)) = tail.read(&path, 256 * 1024, false, None) {
                for line in bytes.split(|b| *b == b'\n').filter(|l| !l.is_empty()) {
                    if let Some(event) = ag_event(line, id, client) {
                        incoming |= self.store.accept(Product::Antigravity, event, true, now);
                    }
                }
            }
            next.insert(path, tail);
        }
        self.ag = next;
        incoming
    }
    fn read_hooks(&mut self, dir: &Path, now: f64) -> bool {
        let mut incoming = false;
        for product in [Product::Antigravity, Product::Codex] {
            let path = dir.join(product.snapshot());
            let mut batch = vec![];
            let journal = path.with_extension("json.events");
            let rotated = self.tails.get(&journal).copied();
            for (file, prior) in [
                (path.with_extension("json.events.previous"), rotated),
                (journal, None),
            ] {
                if let Ok((_, bytes)) = self.tails.entry(file.clone()).or_default().read(
                    &file,
                    300 * 1024,
                    false,
                    prior,
                ) {
                    if bytes.is_empty() {
                        continue;
                    }
                    batch.extend(
                        bytes
                            .split(|b| *b == b'\n')
                            .filter(|s| !s.is_empty())
                            .filter_map(|s| serde_json::from_slice::<Event>(s).ok()),
                    );
                }
            }
            if let Ok(m) = path.symlink_metadata() {
                let stamp = (m.modified().unwrap_or(UNIX_EPOCH), m.len());
                if m.is_file() && m.len() <= 65536 && self.snapshots.get(&path) != Some(&stamp) {
                    if let Ok(file) = regular(&path, OpenOptions::new().read(true)) {
                        if let Ok(e) = serde_json::from_reader(file.take(65536)) {
                            batch.push(e);
                            self.snapshots.insert(path, stamp);
                        }
                    }
                }
            }
            batch.sort_by(|a, b| a.updated_at.total_cmp(&b.updated_at));
            for mut e in batch {
                if product == Product::Antigravity && e.client.is_none() {
                    e.client = e
                        .session
                        .as_deref()
                        .and_then(|s| crate::antigravity(dir.parent()?, s));
                }
                incoming |= self.store.accept(product, e, false, now);
            }
        }
        incoming
    }

    pub fn poll(&mut self, dir: Option<&Path>, logs: Option<&Path>, now: f64) -> (View, bool) {
        self.poll_sources(dir, logs, None, now)
    }
    pub fn poll_sources(
        &mut self,
        dir: Option<&Path>,
        logs: Option<&Path>,
        ag: Option<&Path>,
        now: f64,
    ) -> (View, bool) {
        if logs.is_none() && self.next_scan != 0. {
            self.logs = Logs::default();
            self.next_scan = 0.;
            self.store.clear_source(Product::Codex);
        }
        let mut incoming = dir.is_some_and(|dir| self.read_hooks(dir, now));
        if let Some(root) = ag {
            if now >= self.next_ag || self.next_ag - now > 3. {
                self.next_ag = now + 2.;
                incoming |= self.scan_ag(root, now);
            }
        } else if self.next_ag != 0. {
            self.next_ag = 0.;
            self.ag.clear();
            self.store.clear_source(Product::Antigravity);
        }
        if let Some(root) = logs.filter(|_| now >= self.next_scan || self.next_scan - now > 3.) {
            self.next_scan = now + 2.;
            for e in self.logs.scan(root, now) {
                incoming |= self.store.accept(Product::Codex, e, true, now);
            }
        }
        (self.store.view(now), incoming)
    }
}

fn extract_codex_command(tool: &str, arguments: Option<&serde_json::Value>) -> String {
    if !matches!(
        tool.to_ascii_lowercase().as_str(),
        "bash" | "exec_command" | "shell" | "powershell" | "cmd"
    ) {
        return String::new();
    }
    let Some(val) = arguments else {
        return String::new();
    };
    let parsed;
    let obj = match val {
        serde_json::Value::Object(map) => map,
        serde_json::Value::String(s) => {
            let Ok(serde_json::Value::Object(map)) = serde_json::from_str::<serde_json::Value>(s)
            else {
                return String::new();
            };
            parsed = map;
            &parsed
        }
        _ => return String::new(),
    };
    obj.get("cmd")
        .or_else(|| obj.get("command"))
        .and_then(|v| v.as_str())
        .map(str::to_owned)
        .unwrap_or_default()
}

fn unquote_arg(value: Option<&serde_json::Value>) -> String {
    let Some(raw) = value.and_then(|v| v.as_str()) else {
        return String::new();
    };
    serde_json::from_str::<String>(raw).unwrap_or_else(|_| raw.to_owned())
}

fn ag_event(line: &[u8], id: uuid::Uuid, client: Client) -> Option<Event> {
    #[derive(Deserialize)]
    struct Call {
        name: String,
        #[serde(default)]
        args: Option<serde_json::Value>,
    }
    #[derive(Deserialize)]
    struct Step {
        r#type: String,
        status: String,
        created_at: String,
        step_index: Option<u32>,
        tool_calls: Option<Vec<Call>>,
    }
    let row: Step = serde_json::from_slice(line).ok()?;
    let time = DateTime::parse_from_rfc3339(&row.created_at).ok()?;
    let (state, label, event) = match (row.r#type.as_str(), row.status.as_str()) {
        (_, "CANCELED") => ("idle", "已中断", "Interrupt"),
        ("PLANNER_RESPONSE", "ERROR") => ("oops", "任务遇到错误", "Stop"),
        // Transcript ERROR_MESSAGE entries are usually non-fatal/retried warnings followed by PLANNER_RESPONSE.
        ("ERROR_MESSAGE", _) => ("oops", "工具出错", "ToolError"),
        ("USER_INPUT", _) => ("thinking", "思考中", "SessionStart"),
        ("PLANNER_RESPONSE", status) => {
            let calls = row.tool_calls.as_deref().unwrap_or_default();
            let picked = calls
                .iter()
                .rev()
                .find(|c| {
                    let n = c.name.to_ascii_lowercase();
                    !n.contains("update_focus") && !n.contains("update_steps")
                })
                .or_else(|| calls.last());
            match picked {
                Some(call) => {
                    let args_map = call.args.as_ref().and_then(|v| v.as_object());
                    let cmd = args_map
                        .map(|m| {
                            unquote_arg(
                                m.get("CommandLine")
                                    .or_else(|| m.get("command"))
                                    .or_else(|| m.get("cmd")),
                            )
                        })
                        .unwrap_or_default();
                    let subagent = args_map
                        .map(|m| unquote_arg(m.get("TypeName").or_else(|| m.get("type_name"))))
                        .unwrap_or_default();
                    let (state, label) = crate::ag_tool_with_args(&call.name, &cmd, &subagent);
                    (state, label, "PreToolUse")
                }
                None if status == "DONE" => ("celebrate", "本轮结束", "Stop"),
                None => ("thinking", "思考中", "PreInvocation"),
            }
        }
        (
            "GENERIC" | "VIEW_FILE" | "GREP_SEARCH" | "LIST_DIRECTORY" | "CODE_ACTION"
            | "INVOKE_SUBAGENT" | "RUN_COMMAND" | "FIND_BY_NAME" | "SEARCH_WEB"
            | "BROWSER_SUBAGENT",
            "DONE",
        ) => ("thinking", "整理结果", "PostToolUse"),
        (
            "GENERIC" | "VIEW_FILE" | "GREP_SEARCH" | "LIST_DIRECTORY" | "CODE_ACTION"
            | "INVOKE_SUBAGENT" | "RUN_COMMAND" | "FIND_BY_NAME" | "SEARCH_WEB"
            | "BROWSER_SUBAGENT",
            "ERROR",
        ) => ("oops", "工具出错", "ToolError"),
        _ => return None,
    };
    // Multiple steps often share a whole-second timestamp.
    let updated_at =
        (time.timestamp_micros() + i64::from(row.step_index.unwrap_or(0).min(999999))) as f64 / 1e6;
    Some(Event {
        state: state.into(),
        label: label.into(),
        event: event.into(),
        updated_at,
        session: Some(id.to_string()),
        client: Some(client),
        ..Default::default()
    })
}
