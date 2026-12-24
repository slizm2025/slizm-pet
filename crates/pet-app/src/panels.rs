use super::*;
use pet_core::sessions::Task;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

static TAIL: Mutex<Option<(f64, bool)>> = Mutex::new(None);
static DISMISS_GEN: AtomicU64 = AtomicU64::new(0);
static LEAVING: AtomicBool = AtomicBool::new(false);
#[cfg(windows)]
static TASKS_OPENING: AtomicBool = AtomicBool::new(false);
#[cfg(windows)]
static MENU_OPENING: AtomicBool = AtomicBool::new(false);
#[cfg(windows)]
static MENU_SHOWN_AT: Mutex<Option<Instant>> = Mutex::new(None);
#[cfg(windows)]
static BUBBLE_OPENING: AtomicBool = AtomicBool::new(false);

pub fn cancel_dismiss() {
    LEAVING.store(false, Ordering::SeqCst);
    DISMISS_GEN.fetch_add(1, Ordering::SeqCst);
}

pub fn dismiss(app: &AppHandle, gen: u64) -> Result<()> {
    if DISMISS_GEN.load(Ordering::SeqCst) != gen {
        return Ok(());
    }
    if app.get_webview_window("pet").is_none() || app.state::<State>().lock().unwrap().bubble_count() == 0
    {
        LEAVING.store(false, Ordering::SeqCst);
        if let Some(w) = app.get_webview_window("bubble") {
            platform::destroy(&w)?;
        }
    }
    Ok(())
}

fn place_tasks(app: &AppHandle, w: &WebviewWindow) -> Result<()> {
    if let Some(pet) = app.get_webview_window("pet") {
        let frame = Rect::window(&pet)?;
        let (area, scale) = work_area(&pet, frame.center())?;
        let panel = area.clamp(Rect {
            x: if frame.x - area.x > 428. * scale {
                frame.x - 422. * scale
            } else {
                frame.x + frame.width + 12. * scale
            },
            y: frame.center().y - 204. * scale,
            width: 416. * scale,
            height: 408. * scale,
        });
        move_to(w, Point::new(panel.x, panel.y))?;
    } else {
        w.center()?;
    }
    w.show()?;
    w.set_focus()?;
    Ok(())
}

pub fn tasks(app: &AppHandle) -> Result<()> {
    if let Some(w) = app.get_webview_window("tasks") {
        w.unminimize()?;
        w.show()?;
        w.set_focus()?;
        return Ok(());
    }
    #[cfg(windows)]
    {
        if TASKS_OPENING.swap(true, Ordering::SeqCst) {
            return Ok(());
        }
        let handle = app.clone();
        // On Windows, WebviewWindowBuilder::build() must not run on the main thread (wry#583).
        thread::spawn(move || {
            let built = WebviewWindowBuilder::new(&handle, "tasks", WebviewUrl::App("tasks.html".into()))
                .title("SlizmPet · 任务面板")
                .inner_size(416., 408.)
                .min_inner_size(340., 230.)
                .decorations(false)
                .transparent(true)
                .shadow(false)
                .disable_drag_drop_handler()
                .visible(false)
                .build();
            TASKS_OPENING.store(false, Ordering::SeqCst);
            if let Ok(w) = built {
                let h = handle.clone();
                let _ = handle.run_on_main_thread(move || {
                    let _ = place_tasks(&h, &w);
                });
            }
        });
        Ok(())
    }
    #[cfg(not(windows))]
    {
        let w = WebviewWindowBuilder::new(app, "tasks", WebviewUrl::App("tasks.html".into()))
            .title("SlizmPet · 任务面板")
            .inner_size(410., 390.)
            .min_inner_size(340., 230.)
            .disable_drag_drop_handler()
            .visible(false)
            .build()?;
        place_tasks(app, &w)
    }
}

pub fn follow(w: &WebviewWindow, frame: Rect, count: usize, resize: bool) -> Result<()> {
    if let Some(b) = w.app_handle().get_webview_window("bubble") {
        let (area, scale) = work_area(w, frame.center())?;
        let rect = area.bubble(frame, count, scale);
        if resize {
            rect.place(&b, scale)?;
        } else {
            move_to(&b, Point::new(rect.x, rect.y))?;
        }
        let tail_x = (frame.center().x - rect.x) / scale;
        let below = rect.y >= frame.y;
        *TAIL.lock().unwrap() = Some((tail_x, below));
        let _ = b.eval(format!("window.placeTail?.({tail_x:.1},{below})"));
    }
    Ok(())
}

pub fn sync(app: &AppHandle) -> Result<()> {
    if let Some(w) = app.get_webview_window("tasks") {
        w.eval("window.refresh?.()")?;
    }
    let count = app.state::<State>().lock().unwrap().bubble_count();
    let bubble = app.get_webview_window("bubble");
    let Some(pet) = app.get_webview_window("pet").filter(|_| count > 0) else {
        if let Some(b) = bubble {
            if !LEAVING.swap(true, Ordering::SeqCst) {
                let gen = DISMISS_GEN.fetch_add(1, Ordering::SeqCst) + 1;
                platform::ignore(&b, true)?;
                b.eval("document.body.classList.add('leaving')")?;
                let app = app.clone();
                thread::spawn(move || {
                    thread::sleep(Duration::from_millis(180));
                    dispatch(&app, format!("dismiss:{gen}"));
                });
            }
        }
        return Ok(());
    };
    cancel_dismiss();
    if let Some(b) = bubble {
        follow(&pet, Rect::window(&pet)?, count, true)?;
        platform::ignore(&b, false)?;
        b.eval("document.body.classList.remove('leaving');window.refresh?.()")?;
        return Ok(());
    }
    #[cfg(windows)]
    {
        if BUBBLE_OPENING.swap(true, Ordering::SeqCst) {
            return Ok(());
        }
        let handle = app.clone();
        thread::spawn(move || {
            let built = WebviewWindowBuilder::new(&handle, "bubble", WebviewUrl::App("bubble.html".into()))
                .inner_size(248., 28. + 34. * count as f64)
                .title("SlizmPet · 活动")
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
                .build();
            BUBBLE_OPENING.store(false, Ordering::SeqCst);
            if let Ok(b) = built {
                let h = handle.clone();
                let _ = handle.run_on_main_thread(move || {
                    let count = h.state::<State>().lock().unwrap().bubble_count();
                    if let Some(pet) = h.get_webview_window("pet").filter(|_| count > 0) {
                        cancel_dismiss();
                        if let Ok(frame) = Rect::window(&pet) {
                            let _ = follow(&pet, frame, count, true);
                        }
                        let _ = platform::show(&b);
                        let _ = b.eval("window.refresh?.()");
                    } else {
                        let _ = platform::destroy(&b);
                    }
                });
            }
        });
        Ok(())
    }
    #[cfg(not(windows))]
    {
        let b = WebviewWindowBuilder::new(app, "bubble", WebviewUrl::App("bubble.html".into()))
            .inner_size(248., 28. + 34. * count as f64)
            .title("SlizmPet · 活动")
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
        follow(&pet, Rect::window(&pet)?, count, true)?;
        platform::show(&b)
    }
}

#[tauri::command]
pub fn activities(window: WebviewWindow, state: tauri::State<State>) -> serde_json::Value {
    let (items, quiet, preview, skin) = {
        let pet = state.lock().unwrap();
        let items = match window.label() {
            "tasks" => pet.view.tasks.clone(),
            "bubble" => pet.view.rows.clone(),
            _ => return serde_json::Value::Null,
        };
        (items, pet.settings.quiet, pet.preview, pet.settings.skin())
    };
    let mut icons = serde_json::Map::new();
    for t in &items {
        if !icons.contains_key(t.agent) {
            icons.insert(
                t.agent.into(),
                serde_json::json!(platform::icon_url(t.agent)),
            );
        }
    }
    let tail = (*TAIL.lock().unwrap())
        .map(|(x, below)| serde_json::json!({"x":x,"below":below}));
    serde_json::json!({"items":items,"icons":icons,"quiet":quiet,"preview":preview,"tail":tail,"skin":skin})
}

pub fn activate(app: &AppHandle, task: Option<Task>, list: bool) -> Result<&'static str> {
    if let Some(t) = task {
        if !t.cli() && t.count == 1 && platform::focus(&t) {
            return Ok("已跳转");
        }
        if list {
            return Ok(if t.cli() {
                "请在原终端继续"
            } else {
                "未能激活应用"
            });
        }
    } else if list {
        return Ok("任务已结束");
    }
    tasks(app)?;
    Ok("已打开任务面板")
}

#[tauri::command]
pub async fn select(window: WebviewWindow, agent: String, id: String) -> ResultString {
    let list = window.label() == "tasks";
    if !list && window.label() != "bubble" {
        return Err("invalid window".into());
    }
    let app = window.app_handle().clone();
    let (tx, rx) = std::sync::mpsc::channel();
    window
        .run_on_main_thread(move || {
            let task = {
                let state = app.state::<State>();
                let pet = state.lock().unwrap();
                let items = if list {
                    &pet.view.tasks
                } else {
                    &pet.view.rows
                };
                items
                    .iter()
                    .find(|t| t.id == id && t.agent == agent)
                    .cloned()
            };
            let _ = tx.send(activate(&app, task, list).map_err(|e| e.to_string()));
        })
        .map_err(|e| e.to_string())?;
    rx.recv_timeout(Duration::from_secs(5))
        .map_err(|e| e.to_string())?
}

#[cfg(windows)]
fn place_and_show_menu(app: &AppHandle, w: &WebviewWindow) -> Result<()> {
    const W: f64 = 316.;
    const H: f64 = 576.;
    if let Some(pet) = app.get_webview_window("pet") {
        let frame = Rect::window(&pet)?;
        let (area, scale) = work_area(&pet, frame.center())?;
        let width = W * scale;
        let height = H * scale;
        let x = if frame.x - area.x > width + 8. * scale {
            frame.x - width - 6. * scale
        } else {
            frame.x + frame.width + 6. * scale
        };
        let rect = area.clamp(Rect {
            x,
            y: frame.y + frame.height - height,
            width,
            height,
        });
        rect.place(w, scale)?;
    } else if let Ok(Some(m)) = w.primary_monitor() {
        let scale = m.scale_factor();
        let area = m.work_area();
        let width = (W * scale).round() as i32;
        let height = (H * scale).round() as i32;
        let x = area.position.x + area.size.width as i32 - width - (8. * scale).round() as i32;
        let y = area.position.y + area.size.height as i32 - height - (8. * scale).round() as i32;
        platform::place(w, x.max(area.position.x), y.max(area.position.y), width, height)?;
    }
    *MENU_SHOWN_AT.lock().unwrap() = Some(Instant::now());
    let _ = w.eval("window.refreshMenu?.()");
    w.show()?;
    let _ = w.set_focus();
    Ok(())
}

#[cfg(windows)]
pub fn menu(app: &AppHandle) -> Result<()> {
    if let Some(existing) = app.get_webview_window("menu") {
        if existing.is_visible().unwrap_or(false) {
            let _ = existing.hide();
            return Ok(());
        }
        return place_and_show_menu(app, &existing);
    }
    if MENU_OPENING.swap(true, Ordering::SeqCst) {
        return Ok(());
    }
    let handle = app.clone();
    // Build off the main thread to avoid WebView2 COM re-entrancy deadlock (wry#583).
    thread::spawn(move || {
        let built = WebviewWindowBuilder::new(&handle, "menu", WebviewUrl::App("menu.html".into()))
            .title("SlizmPet · 控制中心")
            .inner_size(316., 576.)
            .transparent(true)
            .decorations(false)
            .shadow(false)
            .resizable(false)
            .skip_taskbar(true)
            .always_on_top(true)
            .visible(false)
            .disable_drag_drop_handler()
            .build();
        MENU_OPENING.store(false, Ordering::SeqCst);
        if let Ok(w) = built {
            let h_focus = handle.clone();
            w.on_window_event(move |event| {
                if matches!(event, tauri::WindowEvent::Focused(false)) {
                    let recent = MENU_SHOWN_AT
                        .lock()
                        .unwrap()
                        .is_some_and(|t| t.elapsed() < Duration::from_millis(300));
                    if !recent {
                        if let Some(m) = h_focus.get_webview_window("menu") {
                            let _ = m.hide();
                        }
                    }
                }
            });
            let h = handle.clone();
            let _ = handle.run_on_main_thread(move || {
                let _ = place_and_show_menu(&h, &w);
            });
        }
    });
    Ok(())
}

#[tauri::command]
pub async fn close_tasks(window: WebviewWindow) {
    if window.label() == "tasks" {
        let _ = window.close();
    }
}

#[tauri::command]
pub async fn menu_state(
    state: tauri::State<'_, State>,
) -> std::result::Result<serde_json::Value, String> {
    let pet = state.lock().map_err(|e| e.to_string())?;
    let mut icons = serde_json::Map::new();
    for t in &pet.view.rows {
        if !icons.contains_key(t.agent) {
            icons.insert(
                t.agent.into(),
                serde_json::json!(platform::icon_url(t.agent)),
            );
        }
    }
    let tones: Vec<[&str; 2]> = crate::sound::TONES.iter().map(|t| [t.0, t.1]).collect();
    Ok(serde_json::json!({
        "settings": pet.settings,
        "preview": pet.preview,
        "hookMessage": pet.hook_message,
        "rows": pet.view.rows,
        "taskCount": pet.view.tasks.len(),
        "icons": icons,
        "tones": tones,
        "volumes": crate::sound::VOLUMES,
    }))
}

#[tauri::command]
pub async fn menu_action(app: AppHandle, id: String) {
    dispatch(&app, id);
}

#[tauri::command]
pub async fn menu_close(app: AppHandle) {
    if let Some(m) = app.get_webview_window("menu") {
        let _ = m.hide();
    }
}
type ResultString = std::result::Result<&'static str, String>;
