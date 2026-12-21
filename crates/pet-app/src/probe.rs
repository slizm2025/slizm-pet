use super::*;
use std::sync::atomic::{AtomicU8, Ordering};
static SEEN: AtomicU8 = AtomicU8::new(0);

pub fn record(message: &str) -> bool {
    let flag = match message {
        "probe:pet" => 1,
        "probe:bubble" => 2,
        "probe:tasks" => 4,
        _ => return false,
    };
    SEEN.fetch_or(flag, Ordering::SeqCst);
    true
}

fn wait_for(test: impl Fn() -> bool) -> bool {
    for _ in 0..100 {
        if test() {
            return true;
        }
        thread::sleep(Duration::from_millis(100));
    }
    false
}

pub fn panels(app: AppHandle) {
    thread::spawn(move || {
        let result = check_panels(&app);
        match result {
            Ok(()) => {
                println!(
                    "PASS native wake, four clients, CLI selection, panel close and bubble expiry"
                );
                app.exit(0)
            }
            Err(e) => {
                eprintln!("Panel probe: {e}");
                app.exit(1)
            }
        }
    });
}

fn check_panels(app: &AppHandle) -> Result<()> {
    use pet_core::{Client, Event, Product};
    use std::io::Write;
    let dir = tempfile::tempdir()?;
    monitor(app.clone(), dir.path().into());
    if !wait_for(|| app.state::<State>().lock().unwrap().bones == 23) {
        return Err("scene not ready".into());
    }
    dispatch(app, "sleep".into());
    if !wait_for(|| app.state::<State>().lock().unwrap().sleeping) {
        return Err("failed to sleep".into());
    }
    thread::sleep(Duration::from_millis(500));
    let publish = |done: bool| -> Result<()> {
        for product in [Product::Antigravity, Product::Codex] {
            let path = dir
                .path()
                .join(product.snapshot())
                .with_extension("json.events");
            let mut log = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(path)?;
            for client in [Client::Desktop, Client::Cli] {
                let (state, event) = if done {
                    ("celebrate", "Stop")
                } else if product == Product::Codex && client == Client::Desktop {
                    ("idle", "PermissionRequest")
                } else {
                    ("coding", "PreToolUse")
                };
                let e = Event {
                    state: state.into(),
                    event: event.into(),
                    session: Some("probe".into()),
                    client: Some(client),
                    updated_at: pet_core::now(),
                    ..Default::default()
                };
                writeln!(log, "{}", serde_json::to_string(&e)?)?;
            }
        }
        Ok(())
    };
    publish(false)?;
    if !wait_for(|| {
        let state = app.state::<State>();
        let pet = state.lock().unwrap();
        pet.bones == 23 && pet.view.rows.len() == 4 && app.get_webview_window("bubble").is_some()
    }) {
        return Err("failed to wake with active bubble".into());
    }
    let pet = app.get_webview_window("pet").ok_or("missing pet")?;
    pet.eval("if(window.pet?.status().state==='waiting')window.__TAURI__.core.invoke('scene_status',{message:'probe:pet'})")?;
    let bubble = app.get_webview_window("bubble").ok_or("missing bubble")?;
    if !wait_for(|| {
        let _=bubble.eval("if(!window.selected && document.querySelectorAll('button').length===4){window.selected=true;window.__TAURI__.core.invoke('scene_status',{message:'probe:bubble'});Array.from(document.querySelectorAll('button')).find(b=>b.textContent.includes('agy CLI'))?.click()}");
        app.get_webview_window("tasks").is_some()
    }) {
        return Err("agy CLI did not open tasks".into());
    }
    let tasks = app.get_webview_window("tasks").unwrap();
    if !wait_for(|| {
        let _=tasks.eval("if(document.querySelectorAll('.time').length===4)window.__TAURI__.core.invoke('scene_status',{message:'probe:tasks'})");
        SEEN.load(Ordering::SeqCst) == 7
    }) {
        return Err(format!("missing rendered state: {}", SEEN.load(Ordering::SeqCst)).into());
    }
    tasks.close()?;
    publish(true)?;
    if !wait_for(|| app.state::<State>().lock().unwrap().view.phase() == "celebrate") {
        return Err("missing completion event".into());
    }
    if !wait_for(|| {
        app.get_webview_window("tasks").is_none() && app.get_webview_window("bubble").is_none()
    }) {
        return Err("windows not released".into());
    }
    Ok(())
}

pub fn run(app: AppHandle) {
    thread::spawn(move || {
        let steps = [
            ("running", 6, 23, "sleep"),
            ("sleep", 16, 0, "hide"),
            ("hidden", 16, 0, "show"),
            ("resumed", 5, 23, "studio"),
            ("studio", 5, 20, "quit"),
        ];
        for (label, seconds, expected, action) in steps {
            thread::sleep(Duration::from_secs(seconds));
            let state = app.state::<State>();
            let pet = state.lock().unwrap();
            let pixels: u32 = pet.mask.iter().map(|b| b.count_ones()).sum();
            let hidden = label == "hidden";
            let bones = pet.bones;
            let native_rest = cfg!(target_os = "macos") && label == "sleep";
            let ok = app.get_webview_window("pet").is_none() == (hidden || native_rest)
                && bones == expected
                && if hidden {
                    pixels == 0
                } else {
                    (300..if native_rest { 4096 } else { 3100 }).contains(&pixels)
                }
                && pet.sleeping == (label == "sleep");
            drop(pet);
            println!("{label} pixels={pixels} bones={bones} ok={ok}");
            if !ok {
                app.exit(1);
                return;
            }
            dispatch(&app, action.to_owned());
        }
    });
}
