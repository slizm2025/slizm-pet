use super::*;
use pet_core::sessions::Task;

static TAIL: Mutex<Option<(f64, bool)>> = Mutex::new(None);

pub fn tasks(app: &AppHandle) -> Result<()> {
    if let Some(w) = app.get_webview_window("tasks") {
        w.unminimize()?;
        w.show()?;
        w.set_focus()?;
        return Ok(());
    }
    let w = WebviewWindowBuilder::new(app, "tasks", WebviewUrl::App("tasks.html".into()))
        .title("SlizmPet · 任务面板")
        .inner_size(410., 390.)
        .min_inner_size(340., 230.)
        .disable_drag_drop_handler()
        .visible(false)
        .build()?;
    if let Some(pet) = app.get_webview_window("pet") {
        let frame = Rect::window(&pet)?;
        let (area, scale) = work_area(&pet, frame.center())?;
        let panel = area.clamp(Rect {
            x: if frame.x - area.x > 428. * scale {
                frame.x - 422. * scale
            } else {
                frame.x + frame.width + 12. * scale
            },
            y: frame.center().y - 195. * scale,
            width: 410. * scale,
            height: 420. * scale,
        });
        move_to(&w, Point::new(panel.x, panel.y))?;
    } else {
        w.center()?;
    }
    w.show()?;
    w.set_focus()?;
    Ok(())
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
            platform::ignore(&b, true)?;
            b.eval("document.body.classList.add('leaving')")?;
            let app = app.clone();
            thread::spawn(move || {
                thread::sleep(Duration::from_millis(180));
                dispatch(&app, "dismiss".into());
            });
        }
        return Ok(());
    };
    let new = bubble.is_none();
    let b = match bubble {
        Some(b) => b,
        None => WebviewWindowBuilder::new(app, "bubble", WebviewUrl::App("bubble.html".into()))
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
            .build()?,
    };
    follow(&pet, Rect::window(&pet)?, count, true)?;
    if new {
        platform::show(&b)?;
    } else {
        platform::ignore(&b, false)?;
        b.eval("document.body.classList.remove('leaving');window.refresh?.()")?;
    }
    Ok(())
}

#[tauri::command]
pub fn activities(window: WebviewWindow, state: tauri::State<State>) -> serde_json::Value {
    let pet = state.lock().unwrap();
    let items = match window.label() {
        "tasks" => &pet.view.tasks,
        "bubble" => &pet.view.rows,
        _ => return serde_json::Value::Null,
    };
    let mut icons = serde_json::Map::new();
    for t in items {
        if !icons.contains_key(t.agent) {
            icons.insert(
                t.agent.into(),
                serde_json::json!(platform::icon_url(t.agent)),
            );
        }
    }
    let tail = (*TAIL.lock().unwrap())
        .map(|(x, below)| serde_json::json!({"x":x,"below":below}));
    serde_json::json!({"items":items,"icons":icons,"quiet":pet.settings.quiet,"preview":pet.preview,"tail":tail})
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
type ResultString = std::result::Result<&'static str, String>;
