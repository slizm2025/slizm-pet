use objc2::{define_class, msg_send, rc::Retained, AnyThread, DefinedClass, MainThreadOnly};
use objc2_app_kit::{
    NSBackingStoreType, NSColor, NSEvent, NSFloatingWindowLevel, NSImage, NSImageScaling,
    NSImageView, NSPanel, NSWindowCollectionBehavior as Behavior, NSWindowStyleMask,
};
use objc2_foundation::{MainThreadMarker, NSData, NSRect};
use std::cell::RefCell;
use std::sync::OnceLock;
use tauri::{AppHandle, Manager, WebviewWindow};
use tauri_nspanel::ManagerExt;

thread_local! {static PANEL:RefCell<Option<Retained<NSPanel>>>=const {RefCell::new(None)};}

fn rest_mask(studio: bool, bytes: &[u8]) -> crate::Result<[u8; 512]> {
    static FORTUNE_MASK: OnceLock<[u8; 512]> = OnceLock::new();
    static STUDIO_MASK: OnceLock<[u8; 512]> = OnceLock::new();
    let slot = if studio { &STUDIO_MASK } else { &FORTUNE_MASK };
    if let Some(mask) = slot.get() {
        return Ok(*mask);
    }
    let pixels = image::load_from_memory(bytes)?
        .resize_exact(64, 64, image::imageops::FilterType::Triangle)
        .into_rgba8();
    let mut mask = [0; 512];
    for (i, p) in pixels.pixels().enumerate() {
        if p[3] >= 64 {
            mask[i / 8] |= 1 << (i % 8);
        }
    }
    Ok(*slot.get_or_init(|| mask))
}

define_class!(
    #[unsafe(super(NSImageView))]
    #[thread_kind = MainThreadOnly]
    #[ivars = AppHandle]
    #[name = "SlizmRestImage"]
    struct RestImage;
    impl RestImage {
        #[unsafe(method(acceptsFirstMouse:))]
        fn first_mouse(&self,_event:Option<&NSEvent>)->bool {true}
        #[unsafe(method(mouseDown:))]
        fn wake(&self,_event:&NSEvent){self.resume(false);}
        #[unsafe(method(rightMouseDown:))]
        fn menu(&self,_event:&NSEvent){self.resume(true);}
    }
);

impl RestImage {
    fn resume(&self, menu: bool) {
        // Defer panel disposal until the AppKit event handler has returned.
        let app = self.ivars().clone();
        std::thread::spawn(move || {
            crate::dispatch(&app, "show".into());
            if menu {
                crate::dispatch(&app, "menu".into());
            }
        });
    }
}

pub fn present(w: &WebviewWindow, studio: bool) -> crate::Result<[u8; 512]> {
    let mtm = MainThreadMarker::new().ok_or("not on main thread")?;
    let mut frame = w
        .get_webview_panel("pet")
        .map_err(|_| "missing pet panel")?
        .as_panel()
        .frame();
    let bytes: &[u8] = if studio {
        include_bytes!("../../../../Sources/Resources/Edge/studio-sleep.png")
    } else {
        include_bytes!("../../../../Sources/Resources/Edge/fortune-sleep.png")
    };
    let image = NSImage::initWithData(NSImage::alloc(), &NSData::with_bytes(bytes))
        .ok_or("missing rest image")?;
    let size = image.size();
    let width = frame.size.width * if studio { 0.6355 } else { 0.5 };
    frame.origin.x += (frame.size.width - width) / 2.;
    frame.origin.y += frame.size.height * if studio { 0.0419 } else { 0.0516 };
    frame.size.width = width;
    frame.size.height = width * size.height / size.width;
    let panel = NSPanel::initWithContentRect_styleMask_backing_defer(
        NSPanel::alloc(mtm),
        frame,
        NSWindowStyleMask::NonactivatingPanel,
        NSBackingStoreType::Buffered,
        false,
    );
    // Retained owns the panel, so AppKit must not release it on close.
    unsafe { panel.setReleasedWhenClosed(false) };
    panel.setLevel(NSFloatingWindowLevel);
    panel.setCollectionBehavior(
        Behavior::CanJoinAllSpaces | Behavior::IgnoresCycle | Behavior::FullScreenAuxiliary,
    );
    panel.setFloatingPanel(true);
    panel.setHidesOnDeactivate(false);
    panel.setHasShadow(false);
    panel.setOpaque(false);
    panel.setBackgroundColor(Some(&NSColor::clearColor()));
    panel.setIgnoresMouseEvents(true);
    let view = RestImage::alloc(mtm).set_ivars(w.app_handle().clone());
    let rect = NSRect::new(Default::default(), frame.size);
    let view: Retained<RestImage> = unsafe { msg_send![super(view),initWithFrame: rect] };
    view.setImageScaling(NSImageScaling::ScaleProportionallyUpOrDown);
    view.setImage(Some(&image));
    panel.setContentView(Some(&view));
    let mask = rest_mask(studio, bytes)?;
    panel.orderFrontRegardless();
    PANEL.with(|slot| slot.replace(Some(panel)));
    Ok(mask)
}

pub fn tick(mask: &[u8; 512]) {
    PANEL.with(|slot| {
        let current = slot.borrow();
        let Some(panel) = current.as_ref() else {
            return;
        };
        let p = panel.mouseLocationOutsideOfEventStream();
        let size = panel.frame().size;
        let x = p.x / size.width;
        let y = 1. - p.y / size.height;
        let hit = (0.0..1.).contains(&x) && (0.0..1.).contains(&y) && {
            let i = (y * 64.) as usize * 64 + (x * 64.) as usize;
            mask[i / 8] & (1 << (i % 8)) != 0
        };
        if panel.ignoresMouseEvents() == hit {
            panel.setIgnoresMouseEvents(!hit);
        }
    });
}

pub fn close() {
    PANEL.with(|slot| {
        if let Some(panel) = slot.take() {
            panel.close();
        }
    });
}
