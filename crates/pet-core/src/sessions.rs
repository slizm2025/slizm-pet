use crate::{identifier, project, Client, Event, Product};
use serde::Serialize;
use std::collections::HashMap;

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct Key(Product, Client, String);

impl Key {
    fn agent(&self) -> &'static str {
        match (self.0, self.1) {
            (Product::Codex, Client::Desktop) => "Codex",
            (Product::Codex, Client::Cli) => "Codex CLI",
            (Product::Antigravity, Client::Desktop) => "Antigravity",
            (Product::Antigravity, Client::Cli) => "agy CLI",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Task {
    pub agent: &'static str,
    pub id: String,
    pub phase: &'static str,
    pub project: Option<String>,
    pub started: f64,
    pub updated_at: f64,
    pub from_log: bool,
    pub ended: bool,
    pub count: usize,
    #[serde(skip)]
    priority: u8,
}

impl Task {
    pub fn deep_link(&self) -> Option<String> {
        if self.agent != "Codex" || self.id.len() != 36 {
            return None;
        }
        uuid::Uuid::parse_str(&self.id)
            .ok()
            .map(|id| format!("codex://threads/{id}"))
    }
    pub fn cli(&self) -> bool {
        self.agent.ends_with(" CLI")
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct View {
    pub tasks: Vec<Task>,
    pub rows: Vec<Task>,
    pub dual: bool,
}

impl View {
    pub fn phase(&self) -> &'static str {
        self.tasks.first().map_or("idle", |t| t.phase)
    }

    // Live clocks run in the panel. Only terminal clocks display updated_at.
    // Compare in order so a change of primary task still reaches the UI.
    pub fn same_presentation(&self, other: &Self) -> bool {
        let same = |a: &[Task], b: &[Task]| {
            a.len() == b.len()
                && a.iter().zip(b).all(|(a, b)| {
                    a.agent == b.agent
                        && a.id == b.id
                        && a.phase == b.phase
                        && a.project == b.project
                        && a.started == b.started
                        && a.from_log == b.from_log
                        && a.count == b.count
                        && a.ended == b.ended
                        && (!a.ended || a.updated_at == b.updated_at)
                })
        };
        self.dual == other.dual && same(&self.tasks, &other.tasks) && same(&self.rows, &other.rows)
    }
}

struct Record {
    task: Task,
    turn: Option<String>,
    previous_turn: Option<String>,
    unknown: bool,
    lifetime: f64,
    hold: Option<(&'static str, f64)>,
    tool: Option<(&'static str, f64)>,
}

fn active_hold(r: &Record, at: f64) -> Option<(&'static str, f64)> {
    if let Some((phase, until)) = r.hold {
        if at < until {
            return Some((phase, until));
        }
    }
    if r.task.phase == "oops" && !r.task.ended && at < r.task.updated_at + 3. {
        return Some(("oops", r.task.updated_at + 3.));
    }
    None
}

fn describe(e: &Event) -> Option<(&'static str, u8, f64)> {
    let (base, priority, lifetime) = match e.state.as_str() {
        "oops" => return Some(("oops", 4, if e.event == "Stop" { 20. } else { 6. })),
        "celebrate" => ("celebrate", 2, 8.),
        "sleep" => ("sleep", 1, 12.),
        "idle" => ("idle", 1, 12.),
        "thinking" => ("thinking", 3, 360.),
        "reading" => ("reading", 3, 300.),
        "coding" => ("coding", 3, 300.),
        "running" => ("running", 3, 300.),
        _ => return None,
    };
    let phase = match e.event.as_str() {
        "UserPromptSubmit" | "SessionStart" => "greeting",
        "PermissionRequest" => return Some(("waiting", 6, 300.)),
        "Interrupt" => "paused",
        "Stop" if base == "idle" => "paused",
        "PostToolUse" | "PostInvocation" => "checking",
        _ => match e.label.as_str() {
            "等待回复" | "等你回复哦" => return Some(("reply", 5, 300.)),
            "查阅资料" | "联网查阅" | "逛插件市场" | "浏览网页中" => "searching",
            "分派子任务" | "派发小精灵" => "dispatch",
            "绘制插画中" => "drawing",
            "翻看清单" | "安排定时任务" => "checking",
            _ => base,
        },
    };
    Some((phase, priority, lifetime))
}

#[derive(Default)]
pub struct Store {
    records: HashMap<Key, Record>,
}

impl Store {
    pub(crate) fn clear_source(&mut self, product: Product) {
        self.records
            .retain(|key, r| key.0 != product || !r.task.from_log);
    }
    pub fn disable_logs(&mut self) {
        self.records.retain(|_, r| !r.task.from_log);
    }

    pub fn accept(&mut self, product: Product, e: Event, from_log: bool, now: f64) -> bool {
        let Some((phase, priority, lifetime)) = describe(&e) else {
            return false;
        };
        let age = now - e.updated_at;
        if e.updated_at <= 0. || !(-5.0..600.).contains(&age) {
            return false;
        }
        let id = e
            .session
            .as_deref()
            .and_then(identifier)
            .unwrap_or_default();
        let desktop = Key(product, Client::Desktop, id.clone());
        let cli = Key(product, Client::Cli, id.clone());
        let key = match e.client {
            Some(Client::Cli) => {
                // A late session_meta can identify an older, more authoritative untyped hook.
                if !id.is_empty()
                    && !self.records.contains_key(&cli)
                    && self.records.get(&desktop).is_some_and(|r| r.unknown)
                {
                    let mut r = self.records.remove(&desktop).unwrap();
                    r.task.agent = cli.agent();
                    r.unknown = false;
                    self.records.insert(cli.clone(), r);
                }
                cli
            }
            Some(Client::Desktop) => {
                if let Some(r) = self.records.get_mut(&desktop) {
                    r.unknown = false;
                }
                desktop
            }
            None if !id.is_empty() && self.records.contains_key(&cli) => {
                if self.records.contains_key(&desktop) {
                    return false;
                }
                cli
            }
            None => desktop,
        };
        let old = self.records.get(&key);
        let turn = e.turn.as_deref().and_then(identifier);
        let new_turn = turn
            .as_ref()
            .zip(old.and_then(|r| r.turn.as_ref()))
            .is_some_and(|(a, b)| a != b);
        let start = phase == "greeting";
        let end = matches!(e.event.as_str(), "Stop" | "Interrupt") || phase == "celebrate";
        if let Some(r) = old {
            let delta = e.updated_at - r.task.updated_at;
            if turn.is_some() && turn == r.previous_turn {
                return false;
            }
            // Millisecond log timestamps can tie. A terminal row wins over work,
            // but never over a different turn or an already accepted terminal.
            if delta < 0. || (delta == 0. && (!end || r.task.ended)) || new_turn && end {
                return false;
            }
            if r.task.ended && !start && !end && !new_turn && turn.is_some() && r.turn.is_some() {
                return false;
            }
            if from_log && !new_turn {
                if r.task.ended && !start {
                    return false;
                }
                let pending = r.task.priority >= 5 && delta < r.lifetime;
                if !r.task.from_log && !end && (delta < 8. || (pending && !start)) {
                    return false;
                }
            }
        }
        let started = old
            .filter(|r| !start && !new_turn && (!r.task.ended || end))
            .map_or(e.updated_at, |r| r.task.started);
        let inherited = old
            .filter(|r| !new_turn && !r.task.ended)
            .and_then(|r| active_hold(r, e.updated_at));
        // Keep sub-frame tool actions visible through rapid successful follow-ups.
        // Never extend the deadline or delay an error, prompt or terminal event.
        let tool = match (phase, e.event.as_str()) {
            (
                "coding" | "reading" | "running" | "drawing" | "searching" | "dispatch",
                "PreToolUse",
            ) => Some((phase, e.updated_at + 0.8)),
            ("checking", "PostToolUse" | "PostInvocation") | ("thinking", "PreInvocation")
                if !new_turn =>
            {
                old.and_then(|r| r.tool)
                    .filter(|(_, until)| e.updated_at < *until)
            }
            _ => None,
        };
        let (stored_phase, hold) = match (phase, e.event.as_str()) {
            ("greeting", _) => ("thinking", Some(("greeting", e.updated_at + 1.7))),
            ("thinking", "PreInvocation") if inherited.is_some() => ("thinking", inherited),
            ("checking", "PostInvocation") => match inherited {
                Some(h) => ("thinking", Some(h)),
                None => ("thinking", Some(("checking", e.updated_at + 3.))),
            },
            ("checking", "PostToolUse") => match inherited {
                Some(("oops", until)) => ("thinking", Some(("oops", until))),
                _ => ("thinking", Some(("checking", e.updated_at + 3.))),
            },
            _ => (phase, None),
        };
        let task = Task {
            agent: key.agent(),
            id,
            phase: stored_phase,
            priority,
            started,
            updated_at: e.updated_at,
            from_log,
            ended: end,
            count: 1,
            project: e
                .project
                .as_deref()
                .and_then(project)
                .or_else(|| old?.task.project.clone()),
        };
        // Retire a completed ID on an unnumbered prompt. A live ID might
        // still belong to this prompt if the log arrived before the hook.
        let previous_turn = old.and_then(|r| {
            if new_turn || (start && turn.is_none() && r.task.ended) {
                r.turn.clone().or_else(|| r.previous_turn.clone())
            } else {
                r.previous_turn.clone()
            }
        });
        let record = Record {
            task,
            turn: turn.or_else(|| old.filter(|_| !start)?.turn.clone()),
            previous_turn,
            unknown: e.client.is_none() && old.is_none_or(|r| r.unknown),
            lifetime,
            hold,
            tool,
        };
        self.records.insert(key, record);
        age < lifetime
    }

    pub fn view(&mut self, now: f64) -> View {
        self.records.retain(|_, r| now - r.task.updated_at < 600.);
        let mut tasks: Vec<_> = self
            .records
            .values()
            .filter_map(|r| {
                let age = now - r.task.updated_at;
                if age >= r.lifetime {
                    return None;
                }
                let mut t = r.task.clone();
                if let Some((phase, until)) = r.tool {
                    if now < until {
                        t.phase = phase;
                        return Some(t);
                    }
                }
                if let Some((phase, until)) = r.hold {
                    if now < until {
                        t.phase = phase;
                        if phase == "oops" {
                            t.priority = 4;
                        }
                    }
                }
                Some(t)
            })
            .collect();
        tasks.sort_by(|a, b| {
            b.priority
                .cmp(&a.priority)
                .then_with(|| b.updated_at.total_cmp(&a.updated_at))
                .then_with(|| (b.agent, &b.id).cmp(&(a.agent, &a.id)))
        });
        let mut rows: Vec<Task> = vec![];
        for task in &tasks {
            if matches!(task.phase, "idle" | "sleep" | "celebrate" | "paused") {
                continue;
            }
            if let Some(row) = rows.iter_mut().find(|t| t.agent == task.agent) {
                row.count += 1;
            } else {
                rows.push(task.clone());
            }
        }
        if rows.is_empty() {
            if let Some(t) = tasks
                .iter()
                .max_by(|a, b| a.updated_at.total_cmp(&b.updated_at))
            {
                if matches!(t.phase, "celebrate" | "paused") && now - t.updated_at < 2.5 {
                    rows.push(t.clone());
                }
            }
        }
        let dual = tasks.iter().filter(|t| t.priority == 3).count() > 1;
        View { tasks, rows, dual }
    }
}
