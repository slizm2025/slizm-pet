use pet_core::sessions::View;

pub const TONES: &[(&str, &str, &[u8])] = &[
    (
        "Piano",
        "轻柔钢琴",
        include_bytes!("../../../Art/Sounds/Piano.wav"),
    ),
    (
        "Harp",
        "月光竖琴",
        include_bytes!("../../../Art/Sounds/Harp.wav"),
    ),
    (
        "Marimba",
        "木琴双音",
        include_bytes!("../../../Art/Sounds/Marimba.wav"),
    ),
    (
        "Garden",
        "花园合奏",
        include_bytes!("../../../Art/Sounds/Garden.wav"),
    ),
];
pub const VOLUMES: [u8; 4] = [25, 50, 75, 100];

pub fn play(settings: &crate::Settings) {
    let bytes = TONES
        .iter()
        .find(|t| t.0 == settings.tone)
        .unwrap_or(&TONES[0])
        .2;
    play_wav(bytes, settings.volume);
}

#[test]
fn quiet_start_and_coalesced_alerts() {
    use pet_core::{sessions::Store, Event, Product};
    let settings: crate::Settings = serde_json::from_str(r#"{"logs":false}"#).unwrap();
    assert!(settings.sounds && settings.ag_logs && !settings.logs);
    assert_eq!((settings.tone.as_str(), settings.volume), ("Piano", 50));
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
    assert!(step("Stop", "oops", 27.));
    assert!(!step("Stop", "oops", 32.));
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
                && !previous.tasks.iter().any(|old| {
                    old.id == t.id
                        && old.agent == t.agent
                        && old.phase == t.phase
                        && old.ended == t.ended
                })
        });
        if play {
            self.last = now;
        }
        play
    }
}

#[cfg(target_os = "macos")]
thread_local! {
    static CURRENT: std::cell::RefCell<Option<objc2::rc::Retained<objc2_app_kit::NSSound>>> = const { std::cell::RefCell::new(None) };
}

#[cfg(target_os = "macos")]
pub fn stop() {
    CURRENT.with(|slot| {
        if let Some(sound) = slot.take() {
            sound.stop();
        }
    });
}

#[cfg(target_os = "macos")]
fn play_wav(bytes: &[u8], volume: u8) {
    use objc2::AnyThread;
    use objc2_app_kit::NSSound;
    use objc2_foundation::NSData;
    stop();
    if let Some(sound) = NSSound::initWithData(NSSound::alloc(), &NSData::with_bytes(bytes)) {
        sound.setVolume(f32::from(volume) / 100.);
        sound.play();
        CURRENT.with(|slot| slot.replace(Some(sound)));
    }
}

#[cfg(windows)]
pub fn stop() {
    unsafe {
        windows_sys::Win32::Media::Audio::PlaySoundW(std::ptr::null(), std::ptr::null_mut(), 0);
    }
}

#[cfg(any(windows, test))]
fn scaled_pcm(bytes: &[u8], volume: u8) -> Vec<u8> {
    // Bundled WAVs use a 44-byte header and mono signed 16-bit PCM.
    let mut wav = bytes.to_vec();
    for sample in wav[44..].as_chunks_mut::<2>().0 {
        let value = i32::from(i16::from_le_bytes(*sample)) * i32::from(volume) / 100;
        *sample = (value as i16).to_le_bytes();
    }
    wav
}

#[test]
fn quiet_presets() {
    for (key, _, bytes) in TONES {
        assert_eq!(&bytes[36..40], b"data");
        assert_eq!(&bytes[22..28], &[1, 0, 192, 93, 0, 0]);
        assert_eq!(&bytes[34..36], &[16, 0]);
        assert_eq!(scaled_pcm(bytes, 100), *bytes);
        let soft = scaled_pcm(bytes, 50);
        assert_eq!(soft[..44], bytes[..44]);
        let samples = soft[44..].as_chunks::<2>().0;
        assert_eq!(samples[0], [0, 0]);
        assert_eq!(samples.last(), Some(&[0, 0]));
        let peak = samples
            .iter()
            .map(|b| i16::from_le_bytes(*b).unsigned_abs())
            .max()
            .unwrap();
        assert!((1600..=2200).contains(&peak), "{key}: {peak}");
        assert!((28800..=40800).contains(&samples.len()));
        // A recognisable second note, not a short click padded with silence.
        for block in samples[..21600].chunks_exact(2400) {
            let power = block
                .iter()
                .map(|b| f64::from(i16::from_le_bytes(*b)).powi(2))
                .sum::<f64>();
            assert!((power / 2400.).sqrt() > 200., "{key} fades too early");
        }
    }
}

#[cfg(windows)]
fn play_wav(bytes: &'static [u8], volume: u8) {
    use windows_sys::Win32::Media::Audio::{PlaySoundW, SND_MEMORY, SND_NODEFAULT, SND_SYNC};
    // Blocking playback stays off the UI thread. Never fall back to a Windows alert.
    std::thread::spawn(move || unsafe {
        let wav = scaled_pcm(bytes, volume);
        PlaySoundW(
            wav.as_ptr().cast(),
            std::ptr::null_mut(),
            SND_MEMORY | SND_NODEFAULT | SND_SYNC,
        );
    });
}
