#![cfg(feature = "monitor")]
use pet_core::{
    files::{atomic_write, replace},
    monitor::{Logs, Monitor},
    sessions::Store,
    Client::*,
    Event,
    Product::*,
};
use serde_json::json;
use std::{fs, io::Write};

const ID: &str = "11111111-1111-4111-8111-1111113fb3c1";

#[test]
fn transcript_without_plugin() {
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path();
    let dir = root.join(format!("antigravity-cli/brain/{ID}/.system_generated/logs"));
    fs::create_dir_all(&dir).unwrap();
    let mut file = fs::File::create(dir.join("transcript.jsonl")).unwrap();
    let now = pet_core::now().floor();
    let stamp = chrono::DateTime::from_timestamp(now as i64, 0)
        .unwrap()
        .to_rfc3339();
    let mut m = Monitor::default();
    writeln!(file,"{}",json!({"type":"USER_INPUT","status":"DONE","created_at":stamp,"step_index":1,"content":"secret"})).unwrap();
    writeln!(file,"{}",json!({"type":"PLANNER_RESPONSE","status":"DONE","created_at":stamp,"step_index":2,"tool_calls":[{"name":"edit_file","args":"secret"}]})).unwrap();
    let (v, inc) = m.poll_sources(None, None, Some(root), now + 1.);
    assert!(inc && v.tasks[0].from_log);
    assert_eq!((v.tasks[0].agent, v.phase()), ("agy CLI", "coding"));
    assert!(!serde_json::to_string(&v).unwrap().contains("secret"));
    writeln!(
        file,
        "{}",
        json!({"type":"PLANNER_RESPONSE","status":"DONE","created_at":stamp,"step_index":3})
    )
    .unwrap();
    assert_eq!(
        m.poll_sources(None, None, Some(root), now + 3.).0.phase(),
        "celebrate"
    );
    assert!(!m.poll_sources(None, None, Some(root), now + 5.).1);
    assert!(m
        .poll_sources(None, None, None, now + 6.)
        .0
        .tasks
        .is_empty());
}
fn event(id: &str, event: &str, state: &str, at: f64) -> Event {
    Event {
        state: state.into(),
        event: event.into(),
        session: Some(id.into()),
        turn: Some("turn2".into()),
        updated_at: at,
        ..Default::default()
    }
}

#[test]
fn expired_attention_does_not_block_fresh_log_work() {
    for product in [Codex, Antigravity] {
        let mut store = Store::default();
        let wait = event(ID, "PermissionRequest", "idle", 100.);
        assert!(store.accept(product, wait, false, 100.));
        let work = |at| event(ID, "PreToolUse", "running", at);
        assert!(!store.accept(product, work(399.), true, 401.));
        assert!(store.view(401.).tasks.is_empty());
        assert!(store.accept(product, work(401.), true, 401.));
        assert_eq!(store.view(401.).phase(), "running");
    }
}

#[test]
fn unnumbered_start_does_not_inherit_the_previous_turn() {
    let mut store = Store::default();
    let mut start = event(ID, "UserPromptSubmit", "thinking", 12.);
    start.turn = None;
    let mut done = event(ID, "Stop", "celebrate", 15.);
    done.turn = Some("turn3".into());
    assert!(store.accept(Codex, event(ID, "Stop", "celebrate", 10.), false, 10.));
    assert!(store.accept(Codex, start, false, 12.));
    assert!(!store.accept(Codex, event(ID, "PreToolUse", "reading", 13.), false, 13.));
    assert!(!store.accept(Codex, event(ID, "Stop", "celebrate", 14.), true, 14.));
    assert!(store.accept(Codex, done, true, 15.));
    let view = store.view(15.);
    assert_eq!(view.phase(), "celebrate");
    assert_eq!(view.tasks[0].started, 12.);
}

#[test]
fn duplicate_prompt_from_hook_keeps_live_log_turn_eligible() {
    let mut store = Store::default();
    let prompt = event(ID, "UserPromptSubmit", "thinking", 10.);
    assert!(store.accept(Codex, prompt, true, 10.));
    let mut hook = event(ID, "UserPromptSubmit", "thinking", 11.);
    hook.turn = None;
    assert!(store.accept(Codex, hook, false, 11.));
    assert!(store.accept(Codex, event(ID, "Stop", "celebrate", 12.), true, 12.));
    assert_eq!(store.view(12.).phase(), "celebrate");
}

#[test]
fn presentation_skips_only_invisible_heartbeats() {
    let mut s = Store::default();
    s.accept(Codex, event(ID, "PreToolUse", "coding", 10.), false, 10.);
    let before = s.view(10.);
    s.accept(Codex, event(ID, "PreToolUse", "coding", 11.), false, 11.);
    assert!(before.same_presentation(&s.view(11.)));
    s.accept(Codex, event(ID, "PreToolUse", "coding", 20.), true, 20.);
    assert!(!before.same_presentation(&s.view(20.)));
    s.accept(Codex, event(ID, "Stop", "celebrate", 21.), false, 21.);
    let done = s.view(21.);
    assert!(!done.same_presentation(&s.view(24.)));
    s.accept(Codex, event(ID, "Stop", "celebrate", 25.), false, 25.);
    assert!(!done.same_presentation(&s.view(25.)));
}

#[test]
fn rapid_tools_never_mask_attention_or_terminals() {
    for product in [Codex, Antigravity] {
        let mut s = Store::default();
        for (ev, state, at) in [
            ("PreToolUse", "coding", 10.),
            ("PostToolUse", "thinking", 10.028),
            ("PostInvocation", "thinking", 10.040),
            ("PreInvocation", "thinking", 10.060),
        ] {
            assert!(s.accept(product, event(ID, ev, state, at), false, at));
        }
        assert_eq!(s.view(10.7).phase(), "coding");
        assert_eq!(s.view(10.81).phase(), "checking");
        assert_eq!(s.view(13.1).phase(), "thinking");
        s.accept(product, event(ID, "PreToolUse", "reading", 14.), false, 14.);
        s.accept(
            product,
            event(ID, "PermissionRequest", "idle", 14.01),
            false,
            14.01,
        );
        assert_eq!(s.view(14.02).phase(), "waiting");
        s.accept(product, event(ID, "PreToolUse", "running", 15.), false, 15.);
        s.accept(
            product,
            event(ID, "PostToolUse", "oops", 15.01),
            false,
            15.01,
        );
        assert_eq!(s.view(15.01).phase(), "oops");
        assert!(s.accept(product, event(ID, "Interrupt", "idle", 15.01), false, 15.01));
        assert!(!s.accept(
            product,
            event(ID, "PostToolUse", "thinking", 15.02),
            false,
            15.02
        ));
        assert_eq!(s.view(15.03).phase(), "paused");
    }
}

#[test]
fn completed_items_are_bounded_and_private() {
    let dir = tempfile::tempdir().unwrap();
    let date = chrono::Local::now();
    let folder = dir.path().join(date.format("%Y/%m/%d").to_string());
    fs::create_dir_all(&folder).unwrap();
    let path = folder.join(format!("rollout-{ID}.jsonl"));
    let mut logs = Logs::default();
    let mut file = fs::File::create(&path).unwrap();
    for (kind, status, expected) in [
        ("FileChange", "completed", Some("coding")),
        ("CommandExecution", "failed", Some("oops")),
        ("FileChange", "failed", Some("oops")),
        ("AgentMessage", "completed", None),
        ("CommandExecution", "completed", None),
    ] {
        writeln!(
            file,
            "{}",
            json!({"type":"event_msg", "timestamp":date.to_rfc3339(),
            "payload":{"type":"item_completed", "item":{"type":kind, "status":status,
                "command":"SECRET", "changes":{"/PRIVATE/path":"SECRET"}}}})
        )
        .unwrap();
        let batch = logs.scan(dir.path(), pet_core::now());
        assert_eq!(batch.first().map(|e| e.state.as_str()), expected);
        let wire = serde_json::to_string(&batch).unwrap();
        assert!(!wire.contains("SECRET") && !wire.contains("PRIVATE"));
    }
}

#[test]
fn grouping_priority_and_stale_log_rejection() {
    let mut s = Store::default();
    for e in [
        event(ID, "UserPromptSubmit", "thinking", 927.),
        event("second", "UserPromptSubmit", "thinking", 978.),
        event(ID, "PermissionRequest", "idle", 990.),
        event("second", "PreToolUse", "coding", 999.),
    ] {
        assert!(s.accept(Codex, e, false, 1000.));
    }
    let v = s.view(1000.);
    assert_eq!(v.phase(), "waiting");
    assert_eq!(v.rows[0].count, 2);
    assert_eq!(
        v.tasks
            .iter()
            .map(|t| 1000. - t.started)
            .collect::<Vec<_>>(),
        [73., 22.]
    );
    assert_eq!(
        v.rows[0].deep_link().unwrap(),
        format!("codex://threads/{ID}")
    );
    assert!(v.tasks[1].deep_link().is_none());
    assert!(s.accept(
        Antigravity,
        event(ID, "PreToolUse", "running", 985.),
        false,
        1000.
    ));
    assert!(!s.accept(
        Codex,
        event(ID, "PreToolUse", "running", 1000.),
        true,
        1000.
    ));
    assert!(s.accept(
        Codex,
        event("third", "PreToolUse", "reading", 993.),
        true,
        1000.
    ));
    assert!(s.view(1000.).dual);
    let mut stale = event(ID, "Stop", "celebrate", 1000.);
    stale.turn = Some("turn1".into());
    assert!(!s.accept(Codex, stale, true, 1000.));
    s.accept(Codex, event(ID, "Stop", "celebrate", 1001.), false, 1001.);
    assert_eq!(s.view(1001.).rows[0].count, 2);
    assert_eq!(s.view(1001.).phase(), "coding");
    assert!(!s.accept(
        Codex,
        event(ID, "PreToolUse", "running", 1011.),
        true,
        1011.
    ));
    assert!(s.accept(
        Codex,
        event("second", "PreToolUse", "reading", 1011.),
        true,
        1011.
    ));
    assert!(s.view(1011.).tasks[0].from_log);
    s.accept(
        Codex,
        event("second", "PreToolUse", "coding", 1012.),
        false,
        1012.,
    );
    assert!(!s.view(1012.).tasks[0].from_log);
    s.disable_logs();
    assert_eq!(s.view(1012.).tasks.len(), 2);
}

#[test]
fn clients_and_legacy_migration() {
    let mut s = Store::default();
    for product in [Antigravity, Codex] {
        for client in [Desktop, Cli] {
            let mut e = event(ID, "PreToolUse", "coding", 100.);
            e.client = Some(client);
            s.accept(product, e, false, 100.);
        }
    }
    let v = s.view(100.);
    assert_eq!(v.rows.len(), 4);
    assert_eq!(v.rows.iter().filter(|t| t.deep_link().is_some()).count(), 1);
    assert!(!s.accept(Codex, event(ID, "Stop", "celebrate", 101.), true, 101.));
    for product in [Antigravity, Codex] {
        let mut end = event(ID, "Stop", "celebrate", 101.);
        end.client = Some(Cli);
        s.accept(product, end, false, 101.);
    }
    assert!(s.view(101.).rows.iter().all(|t| !t.cli()));
    s.accept(
        Codex,
        event("second", "PermissionRequest", "idle", 101.),
        false,
        101.,
    );
    let mut older = event("second", "PreToolUse", "coding", 100.);
    older.client = Some(Cli);
    s.accept(Codex, older, true, 101.);
    let v = s.view(101.);
    assert_eq!(v.tasks.len(), 5);
    assert_eq!((v.rows[0].agent, v.phase()), ("Codex CLI", "waiting"));
}

#[test]
fn presentation_lifetime() {
    let mut s = Store::default();
    s.accept(
        Codex,
        event(ID, "UserPromptSubmit", "thinking", 1.),
        false,
        1.,
    );
    assert_eq!(s.view(1.).phase(), "greeting");
    assert_eq!(s.view(3.).phase(), "thinking");
    // Long reasoning turns (> 120s) stay alive through 360s.
    assert_eq!(s.view(300.).phase(), "thinking");
    assert_eq!(s.view(361.).phase(), "idle");
    s.accept(
        Codex,
        event(ID, "PostToolUse", "thinking", 362.),
        false,
        362.,
    );
    assert_eq!(s.view(364.).phase(), "checking");
    assert_eq!(s.view(365.).phase(), "thinking");
    // PostToolUse error stays 6s; Stop error stays 20s so upstream timeouts are noticeable.
    s.accept(Codex, event(ID, "PostToolUse", "oops", 370.), false, 370.);
    assert_eq!(s.view(375.).phase(), "oops");
    assert_eq!(s.view(376.).phase(), "idle");
    s.accept(Codex, event(ID, "Stop", "oops", 380.), false, 380.);
    assert_eq!(s.view(399.).phase(), "oops");
    assert_eq!(s.view(400.).phase(), "idle");
    s.accept(Codex, event(ID, "Stop", "celebrate", 410.), false, 410.);
    assert_eq!(s.view(412.).rows.len(), 1);
    assert!(s.view(412.5).rows.is_empty());
    assert_eq!(s.view(417.).phase(), "celebrate");
    assert!(s.view(418.).tasks.is_empty());
    assert!(!s.accept(Codex, event(ID, "PreToolUse", "running", 430.), false, 420.));
}

#[test]
fn journal_snapshot_and_legacy_ag_store() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let path = root.join("santa-pet");
    fs::create_dir(&path).unwrap();
    fs::create_dir_all(root.join("antigravity-cli/brain/abc")).unwrap();
    let mut m = Monitor::default();
    let data = serde_json::to_string(&event("abc", "PreToolUse", "coding", 12.)).unwrap();
    fs::write(path.join("state.json.events"), format!("bad\n{data}\n")).unwrap();
    fs::write(path.join("state.json"), data).unwrap();
    let (view, incoming) = m.poll(Some(&path), None, 12.);
    assert!(incoming);
    assert_eq!(view.tasks.len(), 1);
    assert_eq!(view.rows[0].agent, "agy CLI");
    assert!(!m.poll(Some(&path), None, 13.).1);
    assert!(m.poll(None, None, 312.).0.tasks.is_empty());
}

#[test]
fn log_tail_privacy_partial_rotation_and_large_header() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let date = chrono::Local::now();
    let now = pet_core::now();
    let folder = root.join(date.format("%Y/%m/%d").to_string());
    fs::create_dir_all(&folder).unwrap();
    let path = folder.join(format!("rollout-{ID}.jsonl"));
    let row = |kind: &str, p: serde_json::Value| {
        format!(
            "{}\n",
            json!({"timestamp":date.to_rfc3339(),"type":kind,"payload":p})
        )
    };
    let context = row(
        "turn_context",
        json!({"cwd":"/PRIVATE/Studio","turn_id":"turn2"}),
    );
    let tool = row(
        "response_item",
        json!({"type":"function_call","name":"apply_patch","arguments":"SECRET"}),
    );
    let mut logs = Logs::default();
    fs::write(&path, context + &tool).unwrap();
    let batch = logs.scan(root, now);
    assert_eq!(batch[0].project.as_deref(), Some("Studio"));
    assert_eq!(batch[0].state, "coding");
    let wire = serde_json::to_string(&batch).unwrap();
    assert!(!wire.contains("SECRET") && !wire.contains("PRIVATE"));
    let mut file = fs::OpenOptions::new().append(true).open(&path).unwrap();
    file.write_all(
        row("event_msg", json!({"type":"task_complete"}))
            .trim_end()
            .as_bytes(),
    )
    .unwrap();
    assert!(logs.scan(root, now).is_empty());
    file.write_all(b"\n").unwrap();
    drop(file);
    assert_eq!(logs.scan(root, now)[0].event, "Stop");
    let mut file = fs::OpenOptions::new().append(true).open(&path).unwrap();
    for payload in [
        json!({"type":"task_started"}),
        json!({"type":"task_complete","turn_id":"turn2"}),
        json!({"type":"task_complete","turn_id":"turn3"}),
    ] {
        file.write_all(row("event_msg", payload).as_bytes())
            .unwrap();
    }
    drop(file);
    let batch = logs.scan(root, now);
    assert_eq!(batch[0].turn, None);
    assert_eq!(batch[1].turn.as_deref(), Some("turn2"));
    assert_eq!(batch[2].turn.as_deref(), Some("turn3"));
    for (client, source, origin) in [
        (Cli, "cli", "codex_cli_rs"),
        (Desktop, "vscode", "Codex Desktop"),
    ] {
        let header = row("session_meta", json!({"source":source,"originator":origin}));
        let data =
            header + &" ".repeat(300000) + "\n" + &row("event_msg", json!({"type":"task_started"}));
        atomic_write(&path, data.as_bytes()).unwrap();
        let batch = logs.scan(root, now);
        assert_eq!(batch[0].client, Some(client));
        assert_eq!(batch[0].event, "UserPromptSubmit");
        assert!(batch[0].project.is_none());
    }
}

#[test]
fn monitor_double_rotation_and_oversized_complete_line() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path();
    let log = path.join("state.json.events");
    let prev = path.join("state.json.events.previous");
    let mut m = Monitor::default();

    // Write >= 256 KiB, poll, rotate once, write >= 256 KiB again, poll, rotate a second time.
    // On Windows this fails with ERROR_ACCESS_DENIED if Monitor holds `prev` open across polls.
    let pad = " ".repeat(260 * 1024);
    let e1 = serde_json::to_string(&event("rot", "PreToolUse", "reading", 10.)).unwrap();
    fs::write(&log, format!("{pad}\n{e1}\n")).unwrap();
    let (v, incoming) = m.poll(Some(path), None, 10.);
    assert!(incoming && v.phase() == "reading");

    replace(&log, &prev).unwrap();
    let e2 = serde_json::to_string(&event("rot", "PreToolUse", "coding", 11.)).unwrap();
    fs::write(&log, format!("{pad}\n{e2}\n")).unwrap();
    let (v, incoming) = m.poll(Some(path), None, 11.);
    assert!(incoming && v.phase() == "coding");

    replace(&log, &prev).unwrap();
    let e3 = serde_json::to_string(&event("rot", "PreToolUse", "running", 12.)).unwrap();
    fs::write(&log, format!("{e3}\n")).unwrap();
    let (v, incoming) = m.poll(Some(path), None, 12.);
    assert!(incoming && v.phase() == "running");

    // Append an oversized (> 300 KiB) complete line ending in '\n', then verify the tail advances
    // past it and cleanly reads a subsequent normal event.
    {
        let mut f = fs::OpenOptions::new().append(true).open(&log).unwrap();
        writeln!(f, "{}", "x".repeat(320 * 1024)).unwrap();
    }
    assert!(!m.poll(Some(path), None, 13.).1);
    assert!(!m.poll(Some(path), None, 14.).1);
    {
        let mut f = fs::OpenOptions::new().append(true).open(&log).unwrap();
        let e4 = serde_json::to_string(&event("rot", "Stop", "celebrate", 15.)).unwrap();
        writeln!(f, "{e4}").unwrap();
    }
    let (v, incoming) = m.poll(Some(path), None, 15.);
    assert!(incoming && v.phase() == "celebrate");
}

#[test]
fn real_world_tool_classifications() {
    use pet_core::{ag_tool, codex_tool};
    assert_eq!(ag_tool("update_focus"), ("thinking", "整理思路中..."));
    assert_eq!(ag_tool("update_steps"), ("thinking", "翻看清单"));
    assert_eq!(ag_tool("manage_task"), ("thinking", "翻看清单"));
    assert_eq!(ag_tool("send_message"), ("running", "派发小精灵"));
    assert_eq!(ag_tool("post_message"), ("running", "派发小精灵"));
    assert_eq!(ag_tool("view_file"), ("reading", "翻阅文件"));
    assert_eq!(ag_tool("ReadFile"), ("reading", "翻阅文件"));
    assert_eq!(ag_tool("view_image"), ("reading", "查阅资料"));
    assert_eq!(ag_tool("replace_file_content"), ("coding", "打包代码礼物"));
    assert_eq!(ag_tool("create_image"), ("coding", "绘制插画中"));
    assert_eq!(ag_tool("edit_image"), ("coding", "绘制插画中"));
    assert_eq!(ag_tool("GenerateImage"), ("coding", "绘制插画中"));
    assert_eq!(ag_tool("create_schedule"), ("coding", "安排定时任务"));
    assert_eq!(ag_tool("browse_marketplace"), ("reading", "逛插件市场"));
    assert_eq!(ag_tool("web_search"), ("reading", "联网查阅"));
    assert_eq!(codex_tool("write_stdin", ""), ("running", "执行命令"));
    assert_eq!(codex_tool("APPLY_PATCH", ""), ("coding", "编辑代码"));
    assert_eq!(codex_tool("view_image", ""), ("reading", "查阅资料"));
    assert_eq!(codex_tool("generate_image", ""), ("coding", "绘制插画中"));
    assert_eq!(
        codex_tool("exec_command", "apply_patch <<'EOF'"),
        ("coding", "编辑代码")
    );
    assert_eq!(
        codex_tool("exec_command", "sed -n '1,80p' src/main.rs"),
        ("reading", "查阅文件")
    );
    assert_eq!(
        codex_tool("exec_command", "sed -i '' 's/a/b/' src/main.rs"),
        ("coding", "编辑代码")
    );
    assert_eq!(
        codex_tool("exec_command", "git diff --stat"),
        ("reading", "查阅文件")
    );
    assert_eq!(
        codex_tool("exec_command", "git commit -m 'test'"),
        ("running", "执行命令")
    );
    assert_eq!(
        codex_tool("exec_command", "nl -ba README.md"),
        ("reading", "查阅文件")
    );
}

#[test]
fn transient_holds_and_post_invocation_transition() {
    let mut s = Store::default();
    // 1. Antigravity SessionStart followed 8ms later by PreInvocation holds greeting for 1.7s.
    assert!(s.accept(
        Antigravity,
        event("ag1", "SessionStart", "thinking", 10.0),
        false,
        10.0
    ));
    assert!(s.accept(
        Antigravity,
        event("ag1", "PreInvocation", "thinking", 10.008),
        false,
        10.01
    ));
    assert_eq!(s.view(10.5).phase(), "greeting");
    assert_eq!(s.view(11.69).phase(), "greeting");
    assert_eq!(s.view(11.7).phase(), "thinking");
    assert_eq!(s.view(300.0).phase(), "thinking");
    assert_eq!(s.view(371.0).phase(), "idle");

    // 2. Active PreToolUse immediately supersedes greeting hold.
    assert!(s.accept(
        Antigravity,
        event("ag2", "SessionStart", "thinking", 400.0),
        false,
        400.0
    ));
    assert!(s.accept(
        Antigravity,
        event("ag2", "PreInvocation", "thinking", 400.008),
        false,
        400.01
    ));
    assert_eq!(s.view(400.1).phase(), "greeting");
    assert!(s.accept(
        Antigravity,
        event("ag2", "PreToolUse", "coding", 400.2),
        false,
        400.2
    ));
    assert_eq!(s.view(400.2).phase(), "coding");

    // 3. Standalone PostInvocation transitions from checking to thinking after 3s (not stuck 360s).
    assert!(s.accept(
        Antigravity,
        event("ag2", "PostInvocation", "thinking", 410.0),
        false,
        410.0
    ));
    assert_eq!(s.view(412.9).phase(), "checking");
    assert_eq!(s.view(413.0).phase(), "thinking");

    // 4. PostToolUse -> +10ms PostInvocation -> +10ms PreInvocation holds checking for 3s.
    assert!(s.accept(
        Antigravity,
        event("ag2", "PostToolUse", "thinking", 420.0),
        false,
        420.0
    ));
    assert!(s.accept(
        Antigravity,
        event("ag2", "PostInvocation", "thinking", 420.01),
        false,
        420.01
    ));
    assert!(s.accept(
        Antigravity,
        event("ag2", "PreInvocation", "thinking", 420.02),
        false,
        420.02
    ));
    assert_eq!(s.view(421.5).phase(), "checking");
    assert_eq!(s.view(422.99).phase(), "checking");
    assert_eq!(s.view(423.0).phase(), "thinking");

    // 5. PostToolUse(oops) -> +16ms PostInvocation -> +10ms PreInvocation holds oops (priority 4) for 3s.
    assert!(s.accept(
        Codex,
        event("cx", "PreToolUse", "coding", 430.5),
        false,
        430.5
    ));
    assert!(s.accept(
        Antigravity,
        event("ag2", "PostToolUse", "oops", 430.0),
        false,
        430.5
    ));
    assert!(s.accept(
        Antigravity,
        event("ag2", "PostInvocation", "thinking", 430.016),
        false,
        430.5
    ));
    assert!(s.accept(
        Antigravity,
        event("ag2", "PreInvocation", "thinking", 430.026),
        false,
        430.5
    ));
    assert_eq!(s.view(431.5).phase(), "oops");
    assert_eq!(s.view(432.99).phase(), "oops");
    // Once oops hold expires at 433.0, ag2 drops to thinking (priority 3) and newer cx (coding) leads.
    assert_eq!(s.view(433.0).phase(), "coding");
    assert_eq!(
        s.view(433.0)
            .tasks
            .iter()
            .find(|t| t.id == "ag2")
            .unwrap()
            .phase,
        "thinking"
    );

    // 6. Parallel tool batch: PostToolUse(oops) -> +70ms PostToolUse(ok) holds oops then settles to thinking.
    assert!(s.accept(
        Antigravity,
        event("ag3", "PostToolUse", "oops", 450.0),
        false,
        450.0
    ));
    assert!(s.accept(
        Antigravity,
        event("ag3", "PostToolUse", "thinking", 450.07),
        false,
        450.1
    ));
    assert_eq!(s.view(452.9).phase(), "oops");
    assert_eq!(
        s.view(453.0)
            .tasks
            .iter()
            .find(|t| t.id == "ag3")
            .unwrap()
            .phase,
        "thinking"
    );

    // 7. Terminal Stop immediately supersedes any active hold.
    assert!(s.accept(
        Antigravity,
        event("ag3", "PostToolUse", "oops", 460.0),
        false,
        460.0
    ));
    assert!(s.accept(
        Antigravity,
        event("ag3", "PostInvocation", "thinking", 460.01),
        false,
        460.02
    ));
    assert!(s.accept(
        Antigravity,
        event("ag3", "Stop", "celebrate", 460.03),
        false,
        460.03
    ));
    assert_eq!(
        s.view(460.1)
            .tasks
            .iter()
            .find(|t| t.id == "ag3")
            .unwrap()
            .phase,
        "celebrate"
    );
}

#[test]
fn all_16_phases_reachability_and_transcript_typed_steps() {
    let cases = [
        ("idle", "idle", "", "", false),
        ("greeting", "thinking", "SessionStart", "新任务开始啦", true),
        (
            "thinking",
            "thinking",
            "PreInvocation",
            "认真思考中...",
            true,
        ),
        ("reading", "reading", "PreToolUse", "翻阅文件", true),
        ("searching", "reading", "PreToolUse", "联网查阅", true),
        ("coding", "coding", "PreToolUse", "打包代码礼物", true),
        ("drawing", "coding", "PreToolUse", "绘制插画中", true),
        ("running", "running", "PreToolUse", "执行终端命令", true),
        ("dispatch", "running", "PreToolUse", "派发小精灵", true),
        (
            "checking",
            "thinking",
            "PostToolUse",
            "步骤完成，继续~",
            true,
        ),
        ("waiting", "idle", "PermissionRequest", "等待授权", true),
        ("reply", "idle", "PreToolUse", "等你回复哦", true),
        ("paused", "idle", "Interrupt", "已中断", true),
        ("oops", "oops", "PostToolUse", "咦，有点小状况", true),
        ("celebrate", "celebrate", "Stop", "本轮结束", true),
        ("sleep", "sleep", "", "", false),
    ];
    for (expected, state, ev, label, has_row) in cases {
        let mut s = Store::default();
        let mut e = event("p", ev, state, 100.);
        e.label = label.into();
        assert!(s.accept(Antigravity, e, false, 100.), "{expected}");
        let v = s.view(100.5);
        assert_eq!(v.phase(), expected);
        assert_eq!(!v.rows.is_empty(), has_row, "bubble row for {expected}");
    }

    // Verify AG transcript typed tool steps (VIEW_FILE, CODE_ACTION, CANCELED) and greeting hold.
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path();
    let dir = root.join(format!("antigravity/brain/{ID}/.system_generated/logs"));
    fs::create_dir_all(&dir).unwrap();
    let mut file = fs::File::create(dir.join("transcript.jsonl")).unwrap();
    let now = pet_core::now().floor();
    let stamp = |at: f64| {
        chrono::DateTime::from_timestamp(at as i64, 0)
            .unwrap()
            .to_rfc3339()
    };
    let mut m = Monitor::default();
    writeln!(
        file,
        "{}",
        json!({"type":"USER_INPUT","status":"DONE","created_at":stamp(now),"step_index":1})
    )
    .unwrap();
    writeln!(
        file,
        "{}",
        json!({"type":"PLANNER_RESPONSE","status":"RUNNING","created_at":stamp(now),"step_index":2})
    )
    .unwrap();
    assert_eq!(
        m.poll_sources(None, None, Some(root), now + 0.5).0.phase(),
        "greeting"
    );
    assert_eq!(
        m.poll_sources(None, None, Some(root), now + 2.0).0.phase(),
        "thinking"
    );
    writeln!(
        file,
        "{}",
        json!({"type":"PLANNER_RESPONSE","status":"DONE","created_at":stamp(now + 4.),"step_index":3,"tool_calls":[{"name":"create_image"}]})
    )
    .unwrap();
    assert_eq!(
        m.poll_sources(None, None, Some(root), now + 4.5).0.phase(),
        "drawing"
    );
    writeln!(
        file,
        "{}",
        json!({"type":"VIEW_FILE","status":"DONE","created_at":stamp(now + 6.),"step_index":4})
    )
    .unwrap();
    assert_eq!(
        m.poll_sources(None, None, Some(root), now + 6.6).0.phase(),
        "checking"
    );
    writeln!(
        file,
        "{}",
        json!({"type":"CODE_ACTION","status":"ERROR","created_at":stamp(now + 9.),"step_index":5})
    )
    .unwrap();
    assert_eq!(
        m.poll_sources(None, None, Some(root), now + 9.5).0.phase(),
        "oops"
    );
    writeln!(
        file,
        "{}",
        json!({"type":"GENERIC","status":"CANCELED","created_at":stamp(now + 12.),"step_index":6})
    )
    .unwrap();
    assert_eq!(
        m.poll_sources(None, None, Some(root), now + 12.5).0.phase(),
        "paused"
    );
}

#[test]
fn log_accurate_command_subagent_and_nonfatal_error_mapping() {
    use pet_core::{ag_tool, ag_tool_with_args, codex_tool};
    assert_eq!(ag_tool("swarm_wait"), ("thinking", "整理思路中..."));
    assert_eq!(
        ag_tool_with_args("run_command", "cd /repo && git -C sub diff --stat", ""),
        ("reading", "查阅文件")
    );
    assert_eq!(
        ag_tool_with_args("run_command", "export PATH=/bin && grep -rn foo .", ""),
        ("reading", "查阅文件")
    );
    assert_eq!(
        ag_tool_with_args("run_command", "cargo test --workspace", ""),
        ("running", "执行终端命令")
    );
    assert_eq!(
        ag_tool_with_args("invoke_subagent", "", "image-generator"),
        ("coding", "绘制插画中")
    );
    assert_eq!(
        ag_tool_with_args("invoke_subagent", "", "browser"),
        ("running", "浏览网页中")
    );
    assert_eq!(
        ag_tool_with_args("invoke_subagent", "", "research"),
        ("reading", "查阅资料")
    );
    assert_eq!(
        codex_tool("exec_command", "env PATH=/usr/bin apply_patch <<'EOF'"),
        ("coding", "编辑代码")
    );
    assert_eq!(
        codex_tool("exec_command", "set -e; defaults read com.apple.finder"),
        ("reading", "查阅文件")
    );
    assert_eq!(
        codex_tool("exec_command", "pgrep -x SlizmPet"),
        ("reading", "查阅文件")
    );
    assert_eq!(
        codex_tool("automation_update", ""),
        ("coding", "安排定时任务")
    );

    // Verify AG transcript: non-fatal ERROR_MESSAGE does not freeze turn; parallel tool_calls skip update_focus;
    // invoke_subagent(image-generator) -> drawing; run_command(git diff) -> reading.
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path();
    let dir = root.join(format!("antigravity/brain/{ID}/.system_generated/logs"));
    fs::create_dir_all(&dir).unwrap();
    let mut file = fs::File::create(dir.join("transcript.jsonl")).unwrap();
    let now = pet_core::now().floor();
    let stamp = |at: f64| {
        chrono::DateTime::from_timestamp(at as i64, 0)
            .unwrap()
            .to_rfc3339()
    };
    let mut m = Monitor::default();
    writeln!(
        file,
        "{}",
        json!({"type":"ERROR_MESSAGE","source":"SYSTEM","status":"DONE","created_at":stamp(now),"step_index":1})
    )
    .unwrap();
    assert_eq!(
        m.poll_sources(None, None, Some(root), now + 0.5).0.phase(),
        "oops"
    );
    writeln!(
        file,
        "{}",
        json!({"type":"PLANNER_RESPONSE","status":"DONE","created_at":stamp(now + 2.),"step_index":2,
               "tool_calls":[{"name":"invoke_subagent","args":{"TypeName":"\"image-generator\""}},
                             {"name":"update_focus","args":{"focus":"\"x\""}}]})
    )
    .unwrap();
    assert_eq!(
        m.poll_sources(None, None, Some(root), now + 2.5).0.phase(),
        "drawing"
    );
    writeln!(
        file,
        "{}",
        json!({"type":"PLANNER_RESPONSE","status":"DONE","created_at":stamp(now + 5.),"step_index":3,
               "tool_calls":[{"name":"run_command","args":{"CommandLine":"\"cd /repo && git diff SECRET\""}}]})
    )
    .unwrap();
    let (v, _) = m.poll_sources(None, None, Some(root), now + 5.5);
    assert_eq!(v.phase(), "reading");
    assert!(!serde_json::to_string(&v).unwrap().contains("SECRET"));

    // Verify Codex rollout: reasoning -> thinking, exec_command(rg/apply_patch) -> reading/coding without leaking command.
    let codex_root = tmp.path().join("codex-sessions");
    let date = chrono::Local::now();
    let folder = codex_root.join(date.format("%Y/%m/%d").to_string());
    fs::create_dir_all(&folder).unwrap();
    let rollout = folder.join(format!("rollout-{ID}.jsonl"));
    let row = |kind: &str, p: serde_json::Value| {
        format!(
            "{}\n",
            json!({"timestamp":date.to_rfc3339(),"type":kind,"payload":p})
        )
    };
    let mut logs = Logs::default();
    fs::write(
        &rollout,
        row("response_item", json!({"type":"reasoning"}))
            + &row(
                "response_item",
                json!({"type":"function_call","name":"exec_command","arguments":r#"{"cmd":"cd /p && rg SECRET ."}"#}),
            ),
    )
    .unwrap();
    let batch = logs.scan(&codex_root, pet_core::now());
    assert_eq!(batch.len(), 1);
    assert_eq!(batch[0].state, "reading");
    assert!(!serde_json::to_string(&batch).unwrap().contains("SECRET"));
}
