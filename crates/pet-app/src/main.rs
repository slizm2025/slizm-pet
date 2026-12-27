#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod geometry;
mod menu;
mod panels;
mod platform;
#[cfg(feature = "probe")]
mod probe;
mod settings;
mod sound;

use geometry::{cursor, move_to, work_area, Drag, Point, Rect, SIDE};
use pet_core::{monitor::Monitor, sessions::View};
use settings::Settings;
use std::{
    sync::Mutex,
    thread,
    time::{Duration, Instant},
};
use tauri::{
    tray::TrayIconBuilder, AppHandle, Manager, RunEvent, WebviewUrl, WebviewWindow,
    WebviewWindowBuilder,
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
type State = Mutex<Pet>;
type MonitorWake = Mutex<Option<std::sync::mpsc::SyncSender<()>>>;

struct Pet {
    hook_message: Option<String>,
    settings: Settings,
    preview: Option<&'static str>,
    view: View,
    probing: bool,
    last_gaze: Instant,
    gaze: (i32, i32),
    last_config: Option<String>,
    docked: bool,
    sleeping: bool,
    hidden: bool,
    drag: Option<Drag>,
    mask: [u8; 512],
    inside: bool,
    ignoring: bool,
    #[cfg(feature = "probe")]
    bones: usize,
}

impl Default for Pet {
    fn default() -> Self {
        Self {
            hook_message: None,
            settings: Settings::default(),
            preview: None,
            view: View::default(),
            probing: false,
            last_gaze: Instant::now(),
            gaze: (0, 0),
            last_config: None,
            docked: false,
            sleeping: false,
            hidden: false,
            drag: None,
            mask: [0; 512],
            inside: false,
            ignoring: true,
            #[cfg(feature = "probe")]
            bones: 0,
        }
    }
}

impl Pet {
    fn bubble_count(&self) -> usize {
        if !self.settings.bubble {
            return 0;
        }
        self.view
            .rows
            .len()
            .max(usize::from(self.preview.is_some()))
    }

    fn update(&mut self, w: &WebviewWindow) -> Result<()> {
        let data = serde_json::json!({"state":self.preview.unwrap_or_else(||self.view.phase()),"dual":self.preview.is_none()&&self.view.dual,"quiet":self.settings.quiet,"snow":self.settings.snow,"busy":self.preview.is_some()||!self.view.tasks.is_empty()}).to_string();
        if self.last_config.as_deref() == Some(data.as_str()) {
            return Ok(());
        }
        w.eval(format!("window.configure?.({data})"))?;
        self.last_config = Some(data);
        Ok(())
    }

    fn present(&mut self, w: &WebviewWindow) -> Result<()> {
        let mode = if self.docked {
            "edge"
        } else if self.sleeping {
            "sleep"
        } else {
            "active"
        };
        self.drag = None;
        self.mask.fill(0);
        #[cfg(feature = "probe")]
        {
            self.bones = 0;
            eprintln!("SlizmPet present: {} {mode}", self.settings.skin());
        }
        self.gaze = (0, 0);
        self.last_config = None;
        w.eval(format!(
            "window.present('{}','{mode}')",
            self.settings.skin()
        ))?;
        self.update(w)
    }

    fn expand(&mut self, w: &WebviewWindow) -> Result<()> {
        if self.docked {
            let center = Rect::window(w)?.center();
            let (area, scale) = work_area(w, center)?;
            let side = self.settings.side() * scale;
            area.clamp(Rect {
                x: center.x - side / 2.,
                y: center.y - side / 2.,
                width: side,
                height: side,
            })
            .place(w, scale)?;
            self.docked = false;
        }
        self.sleeping = false;
        self.present(w)
    }

    fn release(&mut self, w: &WebviewWindow, cancel: bool) -> Result<()> {
        let Some(mut drag) = self.drag.take() else {
            return Ok(());
        };
        w.eval("window.drag(false)")?;
        if self.docked {
            if !cancel {
                self.expand(w)?;
            }
            return Ok(());
        }
        let p = cursor(w)?;
        let (area, scale) = work_area(w, p)?;
        if let Some(frame) = drag.at(p, self.settings.side() * scale) {
            let center = area.clamp(frame).center();
            self.settings.position = Some([center.x, center.y]);
            if let Some(mini) = area
                .dock(frame, p, scale)
                .filter(|_| !cancel && self.settings.dock && self.preview.is_none())
            {
                mini.place(w, scale)?;
                self.docked = true;
                self.present(w)?;
            } else {
                area.clamp(frame).place(w, scale)?;
            }
        } else if !cancel {
            if self.sleeping {
                self.expand(w)?;
            } else {
                w.eval("window.greet()")?;
            }
        }
        Ok(())
    }

    fn tick(&mut self, w: &WebviewWindow) -> Result<()> {
        let p = cursor(w)?;
        let frame = Rect::window(w)?;
        if let Some(drag) = &mut self.drag {
            if platform::primary_button_down() {
                drag.up_since = None;
            } else {
                let since = drag.up_since.get_or_insert_with(Instant::now);
                if since.elapsed() >= Duration::from_millis(80) {
                    return self.release(w, true);
                }
            }
            if !self.docked {
                let moved = drag.moved;
                if let Some(target) = drag.at(p, frame.width) {
                    if !moved {
                        w.eval("window.drag(true)")?;
                    }
                    if target.x.round() != frame.x || target.y.round() != frame.y {
                        move_to(w, Point::new(target.x, target.y))?;
                        panels::follow(w, target, self.bubble_count(), false)?;
                    }
                }
            }
            return Ok(());
        }
        let phase = self.preview.unwrap_or_else(|| self.view.phase());
        if !self.sleeping
            && !self.docked
            && !self.settings.quiet
            && !matches!(phase, "sleep" | "paused")
            && frame.width > 0.
            && frame.height > 0.
            && self.last_gaze.elapsed() >= Duration::from_millis(50)
        {
            self.last_gaze = Instant::now();
            let x = (p.x - frame.x) / frame.width - 0.5;
            let idle = phase == "idle";
            let y = if idle { 0.47 } else { 0.41 } - (p.y - frame.y) / frame.height;
            let distance = x.hypot(y);
            let project = |v: f64| {
                let direction = if idle {
                    v / distance.max(0.34)
                } else {
                    (3. * v).tanh() * (1.8 - distance).clamp(0., 1.)
                };
                (direction * 100.).round() as i32
            };
            let gaze = (project(x), project(y));
            if gaze != self.gaze {
                self.gaze = gaze;
                w.eval(format!("window.look?.({},{})", gaze.0, gaze.1))?;
            }
        }
        let cell = frame.cell(p);
        let inside = cell.is_some();
        if self.inside != inside {
            w.eval(format!("window.track?.({inside})"))?;
            self.inside = inside;
        }
        let hit = cell.is_some_and(|i| self.mask[i / 8] & (1 << (i % 8)) != 0);
        if self.ignoring == hit {
            platform::ignore(w, !hit)?;
            self.ignoring = !hit;
        }
        Ok(())
    }
}

fn create(app: &AppHandle) -> Result<()> {
    let settings = app.state::<State>().lock().unwrap().settings.clone();
    let w = WebviewWindowBuilder::new(app, "pet", WebviewUrl::App("pet.html".into()))
        .inner_size(settings.side(), settings.side())
        .title("SlizmPet")
        .transparent(true)
        .decorations(false)
        .shadow(false)
        .resizable(false)
        .skip_taskbar(true)
        .always_on_top(true)
        .visible(false)
        .focused(false)
        .focusable(false)
        .accept_first_mouse(true)
        .disable_drag_drop_handler()
        .build()?;
    w.set_ignore_cursor_events(true)?;
    position(&w, &settings)?;
    platform::show(&w)
}

fn position(w: &WebviewWindow, s: &Settings) -> Result<()> {
    let center = s.position.map(|[x, y]| Point::new(x, y));
    let (area, scale) = work_area(w, center.unwrap_or(Rect::window(w)?.center()))?;
    let side = s.side() * scale;
    let p = center.unwrap_or_else(|| {
        Point::new(
            area.x + area.width - side / 2. - 32. * scale,
            area.y + area.height - side / 2. - 32. * scale,
        )
    });
    area.clamp(Rect {
        x: p.x - side / 2.,
        y: p.y - side / 2.,
        width: side,
        height: side,
    })
    .place(w, scale)?;
    Ok(())
}

fn action(app: &AppHandle, id: &str) -> Result<()> {
    if id == "quit" {
        app.exit(0);
        return Ok(());
    }
    let state = app.state::<State>();
    let window = app.get_webview_window("pet");
    if matches!(id, "ag-install" | "ag-remove") {
        if state.lock().unwrap().probing {
            return Ok(());
        }
        let root = std::env::home_dir()
            .ok_or("找不到用户目录")?
            .join(".gemini");
        let binary = include_bytes!(concat!(env!("OUT_DIR"), "/native-hook"));
        let install = id == "ag-install";
        let result = pet_core::native_hook::configure(&root, install.then_some(binary.as_slice()));
        state.lock().unwrap().hook_message = Some(match result {
            Ok(()) if install => "已安装，请重启 Antigravity 或 agy".into(),
            Ok(()) => "已卸载，请重启 Antigravity 或 agy".into(),
            Err(e) => format!("Hook 操作失败：{e}"),
        });
        return menu::refresh(app);
    }
    if id == "tasks" {
        return panels::tasks(app);
    }
    if let Some(gen) = id.strip_prefix("dismiss:").and_then(|s| s.parse::<u64>().ok()) {
        return panels::dismiss(app, gen);
    }
    if let Some(agent) = id.strip_prefix("agent:") {
        let task = state
            .lock()
            .unwrap()
            .view
            .rows
            .iter()
            .find(|t| t.agent == agent)
            .cloned();
        panels::activate(app, task, false)?;
        return Ok(());
    }
    if id == "menu" {
        #[cfg(windows)]
        {
            return panels::menu(app);
        }
        #[cfg(not(windows))]
        {
            let menu = app.state::<menu::Active>().lock().unwrap().clone();
            if let Some(w) = window {
                w.popup_menu(&menu)?;
            }
            return Ok(());
        }
    }
    if id == "hide" {
        #[cfg(target_os = "macos")]
        platform::rest::close();
        if let Some(m) = app.get_webview_window("menu") {
            let _ = m.hide();
        }
        panels::cancel_dismiss();
        if let Some(b) = app.get_webview_window("bubble") {
            platform::destroy(&b)?;
        }
        if let Some(w) = window {
            platform::destroy(&w)?;
        }
        let mut pet = state.lock().unwrap();
        *pet = Pet {
            settings: pet.settings.clone(),
            view: std::mem::take(&mut pet.view),
            probing: pet.probing,
            hidden: true,
            ..Pet::default()
        };
        drop(pet);
        return menu::refresh(app);
    }
    let mut pet = state.lock().unwrap();
    let before = pet.settings.clone();
    let prev = pet.preview;
    match id {
        "fortune" | "studio" => pet.settings.studio = id == "studio",
        "live" => pet.preview = None,
        "dock" => pet.settings.dock ^= true,
        "quiet" => pet.settings.quiet ^= true,
        "snow" => pet.settings.snow ^= true,
        "bubble" => pet.settings.bubble ^= true,
        "logs" => pet.settings.logs ^= true,
        "ag-logs" => pet.settings.ag_logs ^= true,
        "sounds" => {
            pet.settings.sounds ^= true;
            if !pet.settings.sounds {
                sound::stop();
            }
        }
        _ if id.starts_with("tone:") => {
            if let Some(tone) = sound::TONES.iter().find(|t| t.0 == &id[5..]) {
                pet.settings.tone = tone.0.into();
            }
        }
        _ if id.starts_with("volume:") => {
            if let Ok(level) = id[7..].parse::<u8>() {
                if sound::VOLUMES.contains(&level) {
                    pet.settings.volume = level;
                }
            }
        }
        "reset" => pet.settings.position = None,
        _ if id.starts_with("phase:") => pet.preview = menu::phase(&id[6..]),
        _ if id.starts_with("size:") => {
            if let Ok(size) = id[5..].parse::<u16>() {
                pet.settings.size = size.clamp(80, 150);
            }
        }
        _ => (),
    }
    let selecting_audio = id.starts_with("tone:") || id.starts_with("volume:");
    if !pet.probing && id == "listen" {
        sound::play(&pet.settings);
    }
    if let Some(w) = window.as_ref() {
        match id {
            "loaded" => pet.present(w)?,
            "fortune" | "studio" => pet.expand(w)?,
            "reset" => {
                position(w, &pet.settings)?;
                pet.docked = false;
                pet.expand(w)?;
            }
            _ if id.starts_with("size:") => {
                let center = Rect::window(w)?.center();
                pet.settings.position = Some([center.x, center.y]);
                position(w, &pet.settings)?;
                if pet.docked {
                    pet.docked = false;
                    pet.present(w)?;
                }
            }
            "dock" if pet.docked && !pet.settings.dock => pet.expand(w)?,
            _ if id.starts_with("phase:") && (pet.docked || pet.sleeping) => pet.expand(w)?,
            "show" if pet.docked || pet.sleeping => pet.expand(w)?,
            "show" => w.eval("window.greet()")?,
            "sleep"
                if !pet.docked
                    && pet.drag.is_none()
                    && pet.preview.is_none()
                    && pet.view.tasks.is_empty() =>
            {
                pet.sleeping = true;
                #[cfg(target_os = "macos")]
                if let Ok(mask) = platform::rest::present(w, pet.settings.studio) {
                    pet.mask = mask;
                    #[cfg(feature = "probe")]
                    {
                        pet.bones = 0;
                    }
                    drop(pet);
                    return platform::destroy(w);
                }
                pet.present(w)?;
            }
            "press" => {
                pet.drag = Some(Drag {
                    start: cursor(w)?,
                    frame: Rect::window(w)?,
                    moved: false,
                    up_since: None,
                });
                return Ok(());
            }
            "release" | "cancel" => pet.release(w, id == "cancel")?,
            _ => pet.update(w)?,
        }
    }
    let changed = pet.settings != before;
    let refresh = changed
        || selecting_audio
        || prev != pet.preview
        || id.starts_with("phase:")
        || id.starts_with("size:")
        || matches!(id, "fortune" | "studio");
    if changed && !pet.probing {
        pet.settings.save(app)?;
    }
    let reopen = window.is_none()
        && (matches!(id, "show" | "fortune" | "studio" | "reset")
            || id.starts_with("phase:")
            || (pet.sleeping && id.starts_with("size:")));
    drop(pet);
    if matches!(id, "logs" | "ag-logs") {
        if let Some(tx) = app.state::<MonitorWake>().lock().unwrap().as_ref() {
            let _ = tx.try_send(());
        }
    }
    if reopen {
        resume(app)?;
    }
    if refresh {
        menu::refresh(app)?;
    }
    panels::sync(app)
}

#[cfg(windows)]
static PET_OPENING: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

fn resume(app: &AppHandle) -> Result<()> {
    #[cfg(windows)]
    {
        use std::sync::atomic::Ordering;
        if app.get_webview_window("pet").is_some() || PET_OPENING.swap(true, Ordering::SeqCst) {
            return Ok(());
        }
        let handle = app.clone();
        thread::spawn(move || {
            let res = create(&handle);
            PET_OPENING.store(false, Ordering::SeqCst);
            if res.is_ok() {
                let h = handle.clone();
                let _ = handle.run_on_main_thread(move || {
                    let state = h.state::<State>();
                    let mut pet = state.lock().unwrap();
                    pet.hidden = false;
                    pet.sleeping = false;
                    pet.ignoring = true;
                    pet.inside = false;
                    pet.last_config = None;
                    pet.mask.fill(0);
                    drop(pet);
                    let _ = panels::sync(&h);
                });
            }
        });
        Ok(())
    }
    #[cfg(not(windows))]
    {
        create(app)?;
        let state = app.state::<State>();
        let mut pet = state.lock().unwrap();
        pet.hidden = false;
        pet.sleeping = false;
        pet.ignoring = true;
        pet.inside = false;
        pet.last_config = None;
        pet.mask.fill(0);
        #[cfg(target_os = "macos")]
        platform::rest::close();
        Ok(())
    }
}

fn dispatch(app: &AppHandle, id: String) {
    let handle = app.clone();
    let _ = app.run_on_main_thread(move || {
        if let Err(e) = action(&handle, &id) {
            eprintln!("{id}: {e}");
        }
    });
}

#[tauri::command]
fn input(app: AppHandle, name: String) {
    if matches!(
        name.as_str(),
        "loaded" | "menu" | "sleep" | "press" | "release" | "cancel"
    ) {
        dispatch(&app, name);
    }
}

#[tauri::command]
fn hit_mask(state: tauri::State<State>, bits: Vec<u8>) {
    if let Ok(mask) = bits.try_into() {
        state.lock().unwrap().mask = mask;
    }
}

#[tauri::command]
fn scene_status(_state: tauri::State<State>, message: String, bones: Option<usize>) {
    #[cfg(feature = "probe")]
    if probe::record(&message) {
        return;
    }
    #[cfg(feature = "probe")]
    if message == "ready" {
        _state.lock().unwrap().bones = bones.unwrap_or_default();
    }
    eprintln!("SlizmPet scene: {message} bones={bones:?}");
}

fn follow_pointer(app: AppHandle) {
    thread::spawn(move || {
        let (send, recv) = std::sync::mpsc::sync_channel(1);
        loop {
            let tx = send.clone();
            let handle = app.clone();
            if app
                .run_on_main_thread(move || {
                    #[cfg(target_os = "macos")]
                    {
                        let state = handle.state::<State>();
                        let pet = state.lock().unwrap();
                        if pet.sleeping && handle.get_webview_window("pet").is_none() {
                            platform::rest::tick(&pet.mask);
                            let _ = tx.send(40);
                            return;
                        }
                    }
                    let delay = if let Some(w) = handle.get_webview_window("pet") {
                        let state = handle.state::<State>();
                        let mut pet = state.lock().unwrap();
                        if pet.hidden {
                            250
                        } else {
                            if let Err(e) = pet.tick(&w) {
                                eprintln!("Pointer: {e}");
                            }
                            if pet.drag.is_some() || pet.inside {
                                16
                            } else {
                                40
                            }
                        }
                    } else {
                        250
                    };
                    let _ = tx.send(delay);
                })
                .is_err()
            {
                break;
            }
            let Ok(ms) = recv.recv() else { break };
            thread::sleep(Duration::from_millis(ms));
        }
    });
}

fn apply_view(app: &AppHandle, view: View, incoming: bool) -> Result<()> {
    let state = app.state::<State>();
    let mut pet = state.lock().unwrap();
    if !(incoming && (pet.preview.is_some() || pet.sleeping)) && pet.view.same_presentation(&view) {
        pet.view = view;
        return Ok(());
    }
    let menu_changed = (pet.preview.is_some() && incoming)
        || pet.view.tasks.len() != view.tasks.len()
        || pet
            .view
            .rows
            .iter()
            .map(|r| (r.agent, r.count, r.phase))
            .ne(view.rows.iter().map(|r| (r.agent, r.count, r.phase)));
    let new_task = view.tasks.iter().any(|t| {
        !t.ended
            && !pet
                .view
                .tasks
                .iter()
                .any(|old| old.id == t.id && old.agent == t.agent && old.started == t.started)
    });
    pet.view = view;
    if incoming {
        pet.preview = None;
    }
    let wake = pet.sleeping && incoming && app.get_webview_window("pet").is_none();
    if let Some(w) = app.get_webview_window("pet") {
        if pet.drag.is_none() && ((pet.sleeping && incoming) || (pet.docked && new_task)) {
            pet.expand(&w)?;
        } else {
            pet.update(&w)?;
        }
    }
    drop(pet);
    if wake {
        resume(app)?;
    }
    if menu_changed {
        menu::refresh(app)?;
    }
    panels::sync(app)
}

fn monitor(app: AppHandle, dir: std::path::PathBuf) {
    thread::spawn(move || {
        use notify::{EventKind, RecursiveMode, Watcher};
        let Some(home) = std::env::home_dir() else {
            return;
        };
        let codex = std::env::var_os("CODEX_HOME")
            .map(std::path::PathBuf::from)
            .unwrap_or_else(|| home.join(".codex"));
        let root = std::env::var_os("SLIZMPET_SESSIONS")
            .map(std::path::PathBuf::from)
            .unwrap_or_else(|| codex.join("sessions"));
        let mut monitor = Monitor::default();
        let mut previous = View::default();
        let mut notifications = sound::Notifications::new(pet_core::now());
        let gemini = home.join(".gemini");
        let (tx, rx) = std::sync::mpsc::sync_channel(1);
        *app.state::<MonitorWake>().lock().unwrap() = Some(tx.clone());
        let mut watcher =
            notify::recommended_watcher(move |result: notify::Result<notify::Event>| {
                if !matches!(
                    result,
                    Ok(notify::Event {
                        kind: EventKind::Access(_),
                        ..
                    })
                ) {
                    let _ = tx.try_send(());
                }
            })
            .ok();
        let mut watching = false;
        let mut scan = true;
        let mut last = Instant::now();
        loop {
            let (logs, ag_logs, sounds) = {
                let state = app.state::<State>();
                let pet = state.lock().unwrap();
                if pet.probing {
                    (false, false, false)
                } else {
                    (pet.settings.logs, pet.settings.ag_logs, pet.settings.sounds)
                }
            };
            if !watching && dir.is_dir() {
                watching = watcher
                    .as_mut()
                    .is_some_and(|w| w.watch(&dir, RecursiveMode::NonRecursive).is_ok());
                scan = true;
            }
            if last.elapsed() >= Duration::from_secs(3) {
                scan = true;
                if !dir.is_dir() {
                    watching = false;
                }
            }
            if scan {
                last = Instant::now();
            }
            let now = pet_core::now();
            let (view, incoming) = monitor.poll_sources(
                scan.then_some(dir.as_path()),
                logs.then_some(root.as_path()),
                ag_logs.then_some(gemini.as_path()),
                now,
            );
            if previous != view || incoming {
                let play = notifications.update(&previous, &view, now) && sounds;
                previous = view.clone();
                let handle = app.clone();
                if app
                    .run_on_main_thread(move || {
                        if play {
                            let state = handle.state::<State>();
                            let pet = state.lock().unwrap();
                            if pet.settings.sounds {
                                sound::play(&pet.settings);
                            }
                        }
                        if let Err(e) = apply_view(&handle, view, incoming) {
                            eprintln!("Task update: {e}");
                        }
                    })
                    .is_err()
                {
                    break;
                }
            }
            let delay = if watching && previous.tasks.is_empty() {
                1000
            } else {
                250
            };
            scan = match rx.recv_timeout(Duration::from_millis(delay)) {
                Ok(()) => {
                    thread::sleep(Duration::from_millis(20));
                    let _ = rx.try_recv();
                    true
                }
                Err(std::sync::mpsc::RecvTimeoutError::Timeout) => !watching,
                Err(_) => {
                    thread::sleep(Duration::from_millis(250));
                    true
                }
            };
        }
    });
}

fn main() {
    tauri::Builder::default()
        .manage(State::default())
        .manage(MonitorWake::default())
        .invoke_handler(tauri::generate_handler![
            input,
            hit_mask,
            scene_status,
            panels::activities,
            panels::select,
            panels::close_tasks,
            panels::menu_state,
            panels::menu_action,
            panels::menu_close
        ])
        .setup(|app| {
            platform::setup(app)?;
            let probing = cfg!(feature = "probe")
                && std::env::args().any(|arg| matches!(arg.as_str(), "--probe" | "--probe-panels"));
            let snapshot = {
                let state = app.state::<State>();
                let mut pet = state.lock().unwrap();
                pet.probing = probing;
                if !probing {
                    pet.settings = Settings::load(app.handle());
                }
                menu::Snapshot::from_pet(&pet)
            };
            let menu = menu::build(app.handle(), &snapshot)?;
            let tray = TrayIconBuilder::with_id("main")
                .tooltip("SlizmPet")
                .menu(&menu)
                .icon(menu::icon()?);
            #[cfg(windows)]
            let tray = tray
                .show_menu_on_left_click(false)
                .on_tray_icon_event(|tray, event| {
                    if let tauri::tray::TrayIconEvent::Click {
                        button: tauri::tray::MouseButton::Left,
                        button_state: tauri::tray::MouseButtonState::Up,
                        ..
                    } = event
                    {
                        dispatch(tray.app_handle(), "menu".into());
                    }
                });
            tray.build(app)?;
            app.manage(Mutex::new(menu));
            app.on_menu_event(|app, event| dispatch(app, event.id().0.clone()));
            create(app.handle())?;
            follow_pointer(app.handle().clone());
            if !probing {
                if let Some(home) = std::env::home_dir() {
                    monitor(app.handle().clone(), home.join(".gemini/santa-pet"));
                }
            }
            #[cfg(feature = "probe")]
            if probing {
                if std::env::args().any(|arg| arg == "--probe-panels") {
                    probe::panels(app.handle().clone());
                } else {
                    probe::run(app.handle().clone());
                }
            }
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("SlizmPet startup failed")
        .run(|_, event| {
            if let RunEvent::ExitRequested {
                api, code: None, ..
            } = event
            {
                api.prevent_exit();
            }
        });
}
