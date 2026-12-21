use crate::{platform, Pet, Result, State};
use std::sync::Mutex;
use tauri::{
    image::Image,
    menu::{CheckMenuItem, Menu, MenuBuilder, SubmenuBuilder},
    AppHandle, Manager,
};

const GROUPS: &[(&str, &[(&str, &str)])] = &[
    (
        "日常",
        &[("idle", "待机"), ("greeting", "挥手"), ("sleep", "打盹")],
    ),
    (
        "工作",
        &[
            ("thinking", "思考"),
            ("reading", "查阅文件"),
            ("searching", "检索资料"),
            ("coding", "编辑代码"),
            ("drawing", "绘制插画"),
            ("running", "执行命令"),
            ("dispatch", "分派任务"),
            ("checking", "整理结果"),
        ],
    ),
    (
        "等待与结果",
        &[
            ("waiting", "等待授权"),
            ("reply", "等待回复"),
            ("paused", "已中断"),
            ("oops", "出现错误"),
            ("celebrate", "已完成"),
        ],
    ),
];
pub fn phase(id: &str) -> Option<&'static str> {
    GROUPS
        .iter()
        .flat_map(|(_, items)| items.iter())
        .find(|(name, _)| *name == id)
        .map(|(name, _)| *name)
}
pub fn icon() -> tauri::Result<Image<'static>> {
    Image::from_bytes(include_bytes!("../../../build/Tray.png"))
}
pub fn build(app: &AppHandle, pet: &Pet) -> Result<Menu<tauri::Wry>> {
    let s = &pet.settings;
    let mut menu = MenuBuilder::new(app)
        .text("show", "显示 / 展开")
        .text("tasks", format!("任务面板 ({})", pet.view.tasks.len()));
    for row in &pet.view.rows {
        let id = format!("agent:{}", row.agent);
        let mut label = row.agent.to_string();
        if row.count > 1 {
            label.push_str(&format!(" ×{}", row.count));
        }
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
        for (name, title) in *items {
            sub = sub.item(&check(
                &format!("phase:{name}"),
                title,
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
    let state = app.state::<State>();
    let pet = state.lock().unwrap();
    let next = build(app, &pet)?;
    drop(pet);
    if let Some(tray) = app.tray_by_id("main") {
        tray.set_menu(Some(next.clone()))?;
    }
    if let Some(m) = app.get_webview_window("menu") {
        let _ = m.eval("window.refreshMenu?.()");
    }
    *app.state::<Active>().lock().unwrap() = next;
    Ok(())
}
