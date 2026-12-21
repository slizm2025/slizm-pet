use pet_core::files::{atomic_write, private_dir};
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Manager};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub studio: bool,
    pub size: u16,
    pub position: Option<[f64; 2]>,
    pub dock: bool,
    pub snow: bool,
    pub quiet: bool,
    pub bubble: bool,
    pub logs: bool,
    pub ag_logs: bool,
    pub sounds: bool,
    pub tone: String,
    pub volume: u8,
}
impl Default for Settings {
    fn default() -> Self {
        Self {
            studio: false,
            size: 100,
            position: None,
            dock: true,
            snow: true,
            quiet: false,
            bubble: true,
            logs: true,
            ag_logs: true,
            sounds: true,
            tone: crate::sound::TONES[0].0.into(),
            volume: 50,
        }
    }
}
impl Settings {
    pub fn load(app: &AppHandle) -> Self {
        let mut s: Self = app
            .path()
            .app_config_dir()
            .ok()
            .and_then(|dir| std::fs::read(dir.join("settings.json")).ok())
            .and_then(|bytes| serde_json::from_slice(&bytes).ok())
            .unwrap_or_default();
        s.size = s.size.clamp(80, 150);
        if !crate::sound::TONES.iter().any(|tone| tone.0 == s.tone) {
            s.tone = Self::default().tone;
        }
        if !crate::sound::VOLUMES.contains(&s.volume) {
            s.volume = Self::default().volume;
        }
        s
    }
    pub fn save(&self, app: &AppHandle) -> crate::Result<()> {
        let dir = app.path().app_config_dir()?;
        private_dir(&dir)?;
        atomic_write(
            &dir.join("settings.json"),
            &serde_json::to_vec_pretty(self)?,
        )?;
        Ok(())
    }
    pub fn side(&self) -> f64 {
        crate::SIDE * f64::from(self.size) / 100.
    }
    pub fn skin(&self) -> &'static str {
        if self.studio {
            "studio"
        } else {
            "fortune"
        }
    }
}
