use pet_core::sessions::View;

const CHIME: &[u8] = include_bytes!("../../../build/Chime.wav");

#[test]
fn quiet_start_and_coalesced_alerts() {
    use pet_core::{sessions::Store, Event, Product};
    let settings: crate::Settings = serde_json::from_str(r#"{"logs":false}"#).unwrap();
    assert!(settings.sounds && settings.ag_logs && !settings.logs);
    let mut sound = Notifications::new(10.);
    let mut store = Store::default();
    let mut previous = View::default();
    let mut step = |event: &str, state: &str, at: f64| {
        store.accept(
            Product::Codex,
            Event {
                event: event.into(),
                state: state.into(),
                updated_at: at,
                ..Default::default()
            },
            false,
            at,
        );
        let view = store.view(at);
        let played = sound.update(&previous, &view, at);
        previous = view;
        played
    };
    assert!(!step("Stop", "celebrate", 9.));
    assert!(!step("PreToolUse", "running", 11.));
    assert!(step("PermissionRequest", "idle", 12.));
    assert!(!step("PermissionRequest", "idle", 17.));
    assert!(step("Stop", "celebrate", 18.));
    assert!(!step("Stop", "oops", 19.));
    assert!(!step("PostToolUse", "oops", 25.));
    assert!(!step("PreToolUse", "running", 26.));
    assert!(step("Stop", "oops", 27.));
}

pub struct Notifications {
    launched: f64,
    last: f64,
}

impl Notifications {
    pub fn new(launched: f64) -> Self {
        Self {
            launched,
            last: f64::NEG_INFINITY,
        }
    }
    pub fn update(&mut self, previous: &View, view: &View, now: f64) -> bool {
        if now - self.last < 4. {
            return false;
        }
        let play = view.tasks.iter().any(|t| {
            t.updated_at >= self.launched
                && (0.0..=5.).contains(&(now - t.updated_at))
                && (matches!(t.phase, "waiting" | "reply" | "celebrate")
                    || (t.phase == "oops" && t.ended))
                && !previous
                    .tasks
                    .iter()
                    .any(|old| old.id == t.id && old.agent == t.agent && old.phase == t.phase)
        });
        if play {
            self.last = now;
        }
        play
    }
}

#[cfg(target_os = "macos")]
pub fn play() {
    use objc2::{rc::Retained, AnyThread};
    use objc2_app_kit::NSSound;
    use objc2_foundation::NSData;
    thread_local! {
        static SOUND: Option<Retained<NSSound>> = NSSound::initWithData(NSSound::alloc(), &NSData::with_bytes(CHIME));
    }
    SOUND.with(|sound| {
        if let Some(sound) = sound {
            sound.play();
        }
    });
}

#[cfg(windows)]
pub fn play() {
    use windows_sys::Win32::Media::Audio::{PlaySoundW, SND_MEMORY, SND_NODEFAULT, SND_SYNC};
    // Blocking playback stays off the UI thread. Never fall back to a Windows alert.
    std::thread::spawn(|| unsafe {
        PlaySoundW(
            CHIME.as_ptr().cast(),
            std::ptr::null_mut(),
            SND_MEMORY | SND_NODEFAULT | SND_SYNC,
        );
    });
}
