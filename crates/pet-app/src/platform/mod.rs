#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "macos")]
pub mod rest;
#[cfg(target_os = "macos")]
pub use macos::*;
#[cfg(windows)]
mod windows;
#[cfg(windows)]
pub use windows::*;

use base64::prelude::*;
use std::sync::OnceLock;
use tauri::image::Image;

struct Artwork {
    pixels: Image<'static>,
    url: String,
}
fn stamp_cli_badge(img: image::DynamicImage, accent: [u8; 4]) -> image::DynamicImage {
    let mut canvas = img.resize_exact(48, 48, image::imageops::FilterType::Lanczos3).to_rgba8();
    let (x0, y0, x1, y1) = (22i32, 26i32, 46i32, 46i32);
    let inside_rounded = |x: i32, y: i32, pad: i32, r: i32| -> bool {
        let (lx, ly, rx, ry) = (x0 - pad, y0 - pad, x1 + pad, y1 + pad);
        if x < lx || x > rx || y < ly || y > ry {
            return false;
        }
        let dx = if x < lx + r {
            lx + r - x
        } else if x > rx - r {
            x - (rx - r)
        } else {
            0
        };
        let dy = if y < ly + r {
            ly + r - y
        } else if y > ry - r {
            y - (ry - r)
        } else {
            0
        };
        dx * dx + dy * dy <= r * r
    };
    for y in (y0 - 2).max(0)..=(y1 + 2).min(47) {
        for x in (x0 - 2).max(0)..=(x1 + 2).min(47) {
            if inside_rounded(x, y, 0, 5) {
                let t = ((y - y0) as f32 / (y1 - y0) as f32).clamp(0., 1.);
                let r = (47. * (1. - t) + 21. * t).round() as u8;
                let g = (53. * (1. - t) + 24. * t).round() as u8;
                let b = (66. * (1. - t) + 33. * t).round() as u8;
                canvas.put_pixel(x as u32, y as u32, image::Rgba([r, g, b, 255]));
            } else if inside_rounded(x, y, 1, 6) {
                canvas.put_pixel(x as u32, y as u32, image::Rgba([248, 250, 252, 245]));
            }
        }
    }
    let mut plot = |x: i32, y: i32, color: [u8; 4]| {
        for dy in 0..=1 {
            for dx in 0..=1 {
                let (px, py) = ((x + dx) as u32, (y + dy) as u32);
                if px < 48 && py < 48 {
                    canvas.put_pixel(px, py, image::Rgba(color));
                }
            }
        }
    };
    let white = [245, 248, 252, 255];
    for step in 0..=4 {
        plot(27 + step, 31 + step, white);
        plot(27 + step, 39 - step, white);
    }
    for x in 35..=41 {
        plot(x, 39, accent);
    }
    image::DynamicImage::ImageRgba8(canvas)
}

fn artwork(agent: &str) -> Option<&'static Artwork> {
    static CODEX: OnceLock<Artwork> = OnceLock::new();
    static AG: OnceLock<Artwork> = OnceLock::new();
    static CODEX_CLI: OnceLock<Artwork> = OnceLock::new();
    static AG_CLI: OnceLock<Artwork> = OnceLock::new();
    let (cache, parent, badge) = match agent {
        "Codex" => (&CODEX, "Codex", None),
        "Antigravity" => (&AG, "Antigravity", None),
        "Codex CLI" => (&CODEX_CLI, "Codex", Some([165, 180, 252, 255])),
        "agy CLI" => (&AG_CLI, "Antigravity", Some([103, 232, 249, 255])),
        _ => return None,
    };
    if cache.get().is_none() {
        let base = load_icon(parent)?;
        let img = match badge {
            Some(accent) => stamp_cli_badge(base, accent),
            None => base.thumbnail(48, 48),
        };
        let mut png = std::io::Cursor::new(vec![]);
        img.write_to(&mut png, image::ImageFormat::Png).ok()?;
        let url = format!(
            "data:image/png;base64,{}",
            BASE64_STANDARD.encode(png.into_inner())
        );
        let small = img.thumbnail(18, 18);
        let pixels = Image::new_owned(small.to_rgba8().into_raw(), small.width(), small.height());
        let _ = cache.set(Artwork { pixels, url });
    }
    cache.get()
}
pub fn icon(agent: &str) -> Option<Image<'static>> {
    Some(artwork(agent)?.pixels.clone())
}
pub fn icon_url(agent: &str) -> Option<&'static str> {
    Some(artwork(agent)?.url.as_str())
}
