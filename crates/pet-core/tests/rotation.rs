#![cfg(feature = "monitor")]
use pet_core::{files::replace, monitor::Monitor, Client, Event};
use std::{fs, io::Write, time::Instant};

// Time only the first poll after rename. One last append races the rotation;
// it must be observed alongside the new journal, without replaying old rows.
#[test]
#[ignore = "local release-mode benchmark"]
fn journal_rotation() {
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path();
    let path = root.join("codex.json.events");
    let previous = root.join("codex.json.events.previous");
    let row = |session: &str, at| {
        let e = Event {
            event: "PreToolUse".into(),
            state: "coding".into(),
            label: "编辑代码".into(),
            turn: Some("11111111-1111-4111-8111-111111111111".into()),
            project: Some("example".into()),
            client: Some(Client::Desktop),
            session: Some(session.into()),
            updated_at: at,
        };
        serde_json::to_string(&e).unwrap() + "\n"
    };
    let mut data = String::new();
    let mut rows = 0;
    while data.len() < 256 * 1024 {
        data.push_str(&row(
            "22222222-2222-4222-8222-222222222222",
            100. + rows as f64 * 0.01,
        ));
        rows += 1;
    }
    let mut samples = Vec::new();
    for _ in 0..101 {
        let mut monitor = Monitor::default();
        fs::write(&path, &data).unwrap();
        assert!(monitor.poll(Some(root), None, 120.).1);
        fs::OpenOptions::new()
            .append(true)
            .open(&path)
            .unwrap()
            .write_all(row("late", 121.).as_bytes())
            .unwrap();
        replace(&path, &previous).unwrap();
        fs::write(&path, row("new", 122.)).unwrap();
        let start = Instant::now();
        let (view, incoming) = monitor.poll(Some(root), None, 122.);
        samples.push(start.elapsed());
        assert!(incoming && view.tasks.len() == 3);
        assert!(!monitor.poll(Some(root), None, 123.).1);
        fs::remove_file(&previous).unwrap();
    }
    samples.sort();
    println!(
        "{rows} prior rows, p50={:?}, p95={:?}",
        samples[50], samples[95]
    );
}
