use crate::{platform, Pet, Result, State};
use std::sync::Mutex;
use tauri::{
    image::Image,
    menu::{CheckMenuItem, Menu, MenuBuilder, SubmenuBuilder},
    AppHandle, Manager,
};

type PhaseSpec = (&'static str, &'static str, &'static str);
const GROUPS: &[(&str, &[PhaseSpec])] = &[
    (
        "日常",
        &[
            ("idle", "待机", "待机 · 抱福卷"),
            ("greeting", "收到请求", "收到请求 · 挥手"),
            ("sleep", "休眠中", "休眠 · 打盹"),
        ],
    ),
    (
        "工作",
        &[
            ("thinking", "思考中", "思考 · 找灵感"),
            ("reading", "查阅文件", "查阅文件 · 看书"),
            ("searching", "检索资料", "检索资料 · 放大镜"),
            ("coding", "编辑代码", "编辑代码 · 打字"),
            ("drawing", "绘制插画", "绘制插画 · 调色"),
            ("running", "执行命令", "执行命令 · 跑步"),
            ("dispatch", "分派任务", "分派任务 · 送信"),
            ("checking", "整理结果", "整理结果 · 勾清单"),
        ],
    ),
    (
        "等待与结果",
        &[
            ("waiting", "等待授权", "等待授权 · 举牌"),
            ("reply", "等待回复", "等待回复 · 歪头"),
            ("paused", "已中断", "已中断 · 收手"),
            ("oops", "出现错误", "出错 · 擦汗"),
            ("celebrate", "已完成", "任务完成 · 举福卷"),
        ],
    ),
];
pub fn phase(id: &str) -> Option<&'static str> {
    GROUPS
        .iter()
        .flat_map(|(_, items)| items.iter())
        .find(|(name, _, _)| *name == id)
        .map(|(name, _, _)| *name)
}
pub fn status_title(id: &str) -> &'static str {
    GROUPS
        .iter()
        .flat_map(|(_, items)| items.iter())
        .find(|(name, _, _)| *name == id)
        .map(|(_, status, _)| *status)
        .unwrap_or("待机")
}
pub fn preview_title(id: &str, studio: bool) -> &'static str {
    if studio {
        match id {
            "idle" => return "待机 · 喝可可",
            "celebrate" => return "任务完成 · 欢呼",
            _ => {}
        }
    }
    GROUPS
        .iter()
        .flat_map(|(_, items)| items.iter())
        .find(|(name, _, _)| *name == id)
        .map(|(_, _, preview)| *preview)
        .unwrap_or("待机")
}
pub fn icon() -> tauri::Result<Image<'static>> {
    Image::from_bytes(include_bytes!("../../../build/Tray.png"))
}
pub struct Snapshot {
    settings: crate::Settings,
    task_count: usize,
    rows: Vec<pet_core::sessions::Task>,
    preview: Option<&'static str>,
    hook_message: Option<String>,
}

impl Snapshot {
    pub fn from_pet(pet: &Pet) -> Self {
        Self {
            settings: pet.settings.clone(),
            task_count: pet.view.tasks.len(),
            rows: pet.view.rows.clone(),
            preview: pet.preview,
            hook_message: pet.hook_message.clone(),
        }
    }
}

pub fn build(app: &AppHandle, pet: &Snapshot) -> Result<Menu<tauri::Wry>> {
    let s = &pet.settings;
    let mut menu = MenuBuilder::new(app)
        .text("show", "显示 / 展开")
        .text("tasks", format!("任务面板 ({})", pet.task_count));
    for row in &pet.rows {
        let id = format!("agent:{}", row.agent);
        let mut label = row.agent.to_string();
        if row.count > 1 {
            label.push_str(&format!(" ×{}", row.count));
        }
        label.push_str(&format!(" · {}", status_title(row.phase)));
        if let Some(icon) = platform::icon(row.agent) {
            menu = menu.icon(id, label, icon);
        } else {
            menu = menu.text(id, label);
        }
    }
    let check = |id: &str, title: &str, on: bool| {
        CheckMenuItem::with_id(app, id, title, true, on, None::<&str>)
    };
    let skins = SubmenuBuilder::new(app, "切换角色")
        .item(&check("fortune", "锦福", !s.studio)?)
        .item(&check("studio", "绘本圣诞", s.studio)?)
        .build()?;
    let mut previews = SubmenuBuilder::new(app, "预览动作");
    for (group, items) in GROUPS {
        let mut sub = SubmenuBuilder::new(app, *group);
        for (name, _, _) in *items {
            sub = sub.item(&check(
                &format!("phase:{name}"),
                preview_title(name, s.studio),
                pet.preview == Some(*name),
            )?);
        }
        previews = previews.item(&sub.build()?);
    }
    let mut sizes = SubmenuBuilder::new(app, "大小");
    for size in [80, 90, 100, 110, 120, 130, 140, 150] {
        sizes = sizes.item(&check(
            &format!("size:{size}"),
            &format!("{size}%"),
            s.size == size,
        )?);
    }
    let mut settings = SubmenuBuilder::new(app, "桌宠设置");
    for (id, title, on) in [
        ("dock", "拖到左右边缘收起", s.dock),
        ("snow", if s.studio { "飘雪" } else { "飘落花瓣" }, s.snow),
        ("quiet", "减少动态效果", s.quiet),
        ("bubble", "任务期间显示气泡", s.bubble),
        ("logs", "Codex 本地日志兜底", s.logs),
        ("ag-logs", "Antigravity 本地日志兜底", s.ag_logs),
        ("sounds", "声音通知", s.sounds),
    ] {
        settings = settings.item(&check(id, title, on)?);
    }
    let mut audio = SubmenuBuilder::new(app, "音效与音量");
    for &(key, label, _) in crate::sound::TONES {
        audio = audio.item(&check(&format!("tone:{key}"), label, s.tone == key)?);
    }
    audio = audio.separator();
    for level in crate::sound::VOLUMES {
        audio = audio.item(&check(
            &format!("volume:{level}"),
            &format!("{level}%"),
            s.volume == level,
        )?);
    }
    settings = settings
        .item(&audio.separator().text("listen", "试听").build()?)
        .text("ag-install", "安装或更新 Antigravity Hook")
        .text("ag-remove", "卸载 Antigravity Hook");
    if let Some(message) = &pet.hook_message {
        settings = settings.item(&tauri::menu::MenuItem::new(
            app,
            message,
            false,
            None::<&str>,
        )?);
    }
    menu = menu.separator().item(&skins).item(&previews.build()?);
    if pet.preview.is_some() {
        menu = menu.text("live", "结束预览，恢复实时");
    }
    Ok(menu
        .item(&sizes.build()?)
        .item(&settings.build()?)
        .text("reset", "重置位置")
        .separator()
        .text("hide", "隐藏")
        .text("quit", "退出")
        .build()?)
}
pub type Active = Mutex<Menu<tauri::Wry>>;
pub fn refresh(app: &AppHandle) -> Result<()> {
    let snapshot = {
        let state = app.state::<State>();
        let pet = state.lock().unwrap();
        Snapshot::from_pet(&pet)
    };
    let next = build(app, &snapshot)?;
    if let Some(tray) = app.tray_by_id("main") {
        tray.set_menu(Some(next.clone()))?;
    }
    if let Some(m) = app.get_webview_window("menu") {
        let _ = m.eval("window.refreshMenu?.()");
    }
    *app.state::<Active>().lock().unwrap() = next;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_sixteen_phases_have_menu_and_status_titles() {
        let all = [
            "idle",
            "greeting",
            "thinking",
            "reading",
            "searching",
            "coding",
            "drawing",
            "running",
            "dispatch",
            "checking",
            "waiting",
            "reply",
            "paused",
            "oops",
            "celebrate",
            "sleep",
        ];
        assert_eq!(GROUPS.iter().map(|(_, items)| items.len()).sum::<usize>(), 16);
        for id in all {
            assert_eq!(phase(id), Some(id));
            assert!(!status_title(id).is_empty());
            assert!(preview_title(id, false).contains('·'));
            assert!(preview_title(id, true).contains('·'));
        }
        assert_eq!(preview_title("idle", false), "待机 · 抱福卷");
        assert_eq!(preview_title("idle", true), "待机 · 喝可可");
        assert_eq!(preview_title("celebrate", false), "任务完成 · 举福卷");
        assert_eq!(preview_title("celebrate", true), "任务完成 · 欢呼");
        assert_eq!(status_title("waiting"), "等待授权");
        assert_eq!(status_title("reply"), "等待回复");
        assert_eq!(status_title("paused"), "已中断");
    }
}
