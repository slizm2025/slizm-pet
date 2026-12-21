use objc2_app_kit::{
    NSApplicationActivationOptions, NSBitmapImageFileType, NSBitmapImageRep, NSRunningApplication,
    NSWorkspace,
};
use objc2_foundation::{NSDictionary, NSString, NSURL};
use tauri::{App, WebviewWindow};
use tauri_nspanel::{
    tauri_panel, CollectionBehavior, ManagerExt, PanelLevel, StyleMask, WebviewWindowExt,
};

tauri_panel! {
    panel!(PetPanel {
        config: {
            can_become_key_window: false,
            can_become_main_window: false,
            is_floating_panel: true
        }
    })
}

pub fn setup(app: &mut App) -> crate::Result<()> {
    app.set_activation_policy(tauri::ActivationPolicy::Accessory);
    app.handle().plugin(tauri_nspanel::init())?;
    Ok(())
}

pub fn show(window: &WebviewWindow) -> crate::Result<()> {
    let panel = window.to_panel::<PetPanel>()?;
    panel.add_style_mask(StyleMask::empty().nonactivating_panel().value())?;
    panel.set_collection_behavior(
        CollectionBehavior::new()
            .can_join_all_spaces()
            .full_screen_auxiliary()
            .ignores_cycle()
            .value(),
    );
    panel.set_level(PanelLevel::Floating.value());
    panel.set_hides_on_deactivate(false);
    panel.set_has_shadow(false);
    panel.set_opaque(false);
    panel.order_front_regardless();
    Ok(())
}

pub fn destroy(window: &WebviewWindow) -> crate::Result<()> {
    if let Ok(panel) = window.get_webview_panel(window.label()) {
        panel.hide();
        panel.to_window();
    }
    window.destroy()?;
    Ok(())
}

pub fn ignore(window: &WebviewWindow, ignore: bool) -> crate::Result<()> {
    window.set_ignore_cursor_events(ignore)?;
    Ok(())
}

pub fn primary_button_down() -> bool {
    objc2_app_kit::NSEvent::pressedMouseButtons() & 1 != 0
}

fn bundle(agent: &str) -> Option<&'static str> {
    match agent {
        "Codex" => Some("com.openai.codex"),
        "Antigravity" => Some("com.google.antigravity"),
        _ => None,
    }
}

pub fn focus(task: &pet_core::sessions::Task) -> bool {
    let Some(id) = bundle(task.agent) else {
        return false;
    };
    let Some(app) =
        NSRunningApplication::runningApplicationsWithBundleIdentifier(&NSString::from_str(id))
            .firstObject()
    else {
        return false;
    };
    if let Some(url) = task
        .deep_link()
        .and_then(|link| NSURL::URLWithString(&NSString::from_str(&link)))
    {
        if NSWorkspace::sharedWorkspace().openURL(&url) {
            return true;
        }
    }
    app.activateWithOptions(NSApplicationActivationOptions::empty())
}

pub fn load_icon(agent: &str) -> Option<image::DynamicImage> {
    let workspace = NSWorkspace::sharedWorkspace();
    let path = workspace
        .URLForApplicationWithBundleIdentifier(&NSString::from_str(bundle(agent)?))?
        .path()?;
    if agent == "Codex" {
        if let Ok(img) = image::open(
            std::path::Path::new(&path.to_string()).join("Contents/Resources/icon-codex-light.png"),
        ) {
            return Some(img);
        }
    }
    let image = workspace.iconForFile(&path);
    let tiff = image.TIFFRepresentation()?;
    let rep = NSBitmapImageRep::imageRepWithData(&tiff)?;
    // An empty property dictionary is valid for PNG export.
    let png = unsafe {
        rep.representationUsingType_properties(NSBitmapImageFileType::PNG, &NSDictionary::new())
    }?;
    image::load_from_memory(&png.to_vec()).ok()
}
