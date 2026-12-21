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
fn blend(dst: &mut image::Rgba<u8>, src: [u8; 4], coverage: f32) {
    let a = (src[3] as f32 / 255.) * coverage.clamp(0., 1.);
    if a <= 0. {
        return;
    }
    let da = dst.0[3] as f32 / 255.;
    let out_a = a + da * (1. - a);
    if out_a <= 0. {
        return;
    }
    for (d, &s) in dst.0[..3].iter_mut().zip(&src[..3]) {
        let v = (s as f32 * a + *d as f32 * da * (1. - a)) / out_a;
        *d = v.round().clamp(0., 255.) as u8;
    }
    dst.0[3] = (out_a * 255.).round().clamp(0., 255.) as u8;
}

fn rounded_sdf(x: f32, y: f32, x0: f32, y0: f32, x1: f32, y1: f32, r: f32) -> f32 {
    let cx = (x0 + x1) * 0.5;
    let cy = (y0 + y1) * 0.5;
    let hx = ((x1 - x0) * 0.5 - r).max(0.);
    let hy = ((y1 - y0) * 0.5 - r).max(0.);
    let qx = (x - cx).abs() - hx;
    let qy = (y - cy).abs() - hy;
    qx.max(0.).hypot(qy.max(0.)) + qx.max(qy).min(0.) - r
}

fn segment_dist(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32) -> f32 {
    let (dx, dy) = (bx - ax, by - ay);
    let len2 = dx * dx + dy * dy;
    let t = if len2 > 0. {
        (((px - ax) * dx + (py - ay) * dy) / len2).clamp(0., 1.)
    } else {
        0.
    };
    (px - (ax + dx * t)).hypot(py - (ay + dy * t))
}

#[cfg(windows)]
pub(crate) fn squircle_tile(
    glyph: image::DynamicImage,
    top: [u8; 3],
    bottom: [u8; 3],
    rim: [u8; 4],
    inset: f32,
) -> image::DynamicImage {
    let size = 128u32;
    let mut canvas = image::RgbaImage::new(size, size);
    let (pad, r) = (6.0f32, 26.0f32);
    let (x0, y0, x1, y1) = (pad, pad, size as f32 - pad, size as f32 - pad);
    for y in 0..size {
        let fy = y as f32 + 0.5;
        let t = ((fy - y0) / (y1 - y0)).clamp(0., 1.);
        let bg = [
            (top[0] as f32 * (1. - t) + bottom[0] as f32 * t).round() as u8,
            (top[1] as f32 * (1. - t) + bottom[1] as f32 * t).round() as u8,
            (top[2] as f32 * (1. - t) + bottom[2] as f32 * t).round() as u8,
            255,
        ];
        for x in 0..size {
            let fx = x as f32 + 0.5;
            let d = rounded_sdf(fx, fy, x0, y0, x1, y1, r);
            if d < 1.0 {
                let p = canvas.get_pixel_mut(x, y);
                blend(p, bg, 0.5 - d);
                if d > -2.4 {
                    let edge = (0.5 - d).clamp(0., 1.) * (1. - ((-d - 0.8) / 1.6).clamp(0., 1.));
                    blend(p, rim, edge);
                }
            }
        }
    }
    let inner = ((size as f32 - pad * 2.) * (1. - inset * 2.)).round() as u32;
    let scaled = glyph
        .resize(inner, inner, image::imageops::FilterType::Lanczos3)
        .to_rgba8();
    let ox = (size - scaled.width()) / 2;
    let oy = (size - scaled.height()) / 2;
    for gy in 0..scaled.height() {
        for gx in 0..scaled.width() {
            let sp = scaled.get_pixel(gx, gy).0;
            if sp[3] > 0 {
                blend(canvas.get_pixel_mut(ox + gx, oy + gy), sp, 1.);
            }
        }
    }
    image::DynamicImage::ImageRgba8(canvas).resize_exact(
        64,
        64,
        image::imageops::FilterType::Lanczos3,
    )
}

fn draw_prompt(
    canvas: &mut image::RgbaImage,
    x0: f32,
    y0: f32,
    w: f32,
    h: f32,
    radius: f32,
    accent: [u8; 4],
) {
    let white = [255, 255, 255, 245];
    let ax = x0 + w * 0.21;
    let ay1 = y0 + h * 0.28;
    let ay2 = y0 + h * 0.72;
    let mx = x0 + w * 0.45;
    let my = y0 + h * 0.50;
    let bx1 = x0 + w * 0.55;
    let bx2 = x0 + w * 0.80;
    let by = y0 + h * 0.71;
    let min_x = (x0.floor() as i32).max(0) as u32;
    let max_x = ((x0 + w).ceil() as i32).min(canvas.width() as i32) as u32;
    let min_y = (y0.floor() as i32).max(0) as u32;
    let max_y = ((y0 + h).ceil() as i32).min(canvas.height() as i32) as u32;
    for y in min_y..max_y {
        let py = y as f32 + 0.5;
        for x in min_x..max_x {
            let px = x as f32 + 0.5;
            let d_chev = segment_dist(px, py, ax, ay1, mx, my)
                .min(segment_dist(px, py, mx, my, ax, ay2))
                - radius;
            if d_chev < 1.0 {
                blend(canvas.get_pixel_mut(x, y), white, 0.5 - d_chev);
            }
            let d_bar = segment_dist(px, py, bx1, by, bx2, by) - radius;
            if d_bar < 1.0 {
                blend(canvas.get_pixel_mut(x, y), accent, 0.5 - d_bar);
            }
        }
    }
}

fn stamp_cli_badge(base: Option<image::DynamicImage>, accent: [u8; 4]) -> image::DynamicImage {
    let size = 128u32;
    let s = size as f32;
    let has_base = base.is_some();
    let mut canvas = match base {
        Some(img) => img
            .resize_exact(size, size, image::imageops::FilterType::Lanczos3)
            .to_rgba8(),
        None => image::RgbaImage::new(size, size),
    };
    if has_base {
        // Mirror macOS SantaBubble.swift: bottom-right badge with soft drop shadow & crisp white halo.
        let (x0, y0, x1, y1) = (s * 0.48, s * 0.56, s * 0.94, s * 0.95);
        let r = s * 0.11;
        let halo = s * 0.028;
        for y in 0..size {
            let fy = y as f32 + 0.5;
            let t = ((fy - y0) / (y1 - y0)).clamp(0., 1.);
            let fill = [
                (47. * (1. - t) + 21. * t).round() as u8,
                (53. * (1. - t) + 24. * t).round() as u8,
                (66. * (1. - t) + 33. * t).round() as u8,
                255,
            ];
            for x in 0..size {
                let fx = x as f32 + 0.5;
                let d_shadow = rounded_sdf(fx, fy - s * 0.018, x0 - halo, y0 - halo, x1 + halo, y1 + halo, r + halo);
                if d_shadow < s * 0.06 {
                    let shadow_a = (1. - (d_shadow.max(0.) / (s * 0.06))).powi(2) * 0.26;
                    blend(canvas.get_pixel_mut(x, y), [0, 0, 0, 255], shadow_a);
                }
                let d_halo = rounded_sdf(fx, fy, x0 - halo, y0 - halo, x1 + halo, y1 + halo, r + halo);
                if d_halo < 1.0 {
                    blend(canvas.get_pixel_mut(x, y), [255, 255, 255, 245], 0.5 - d_halo);
                }
                let d_badge = rounded_sdf(fx, fy, x0, y0, x1, y1, r);
                if d_badge < 1.0 {
                    let p = canvas.get_pixel_mut(x, y);
                    blend(p, fill, 0.5 - d_badge);
                    if d_badge > -2.0 {
                        let rim = (0.5 - d_badge).clamp(0., 1.) * (1. - ((-d_badge - 0.6) / 1.4).clamp(0., 1.));
                        blend(p, [255, 255, 255, 36], rim);
                    }
                }
            }
        }
        draw_prompt(&mut canvas, x0, y0, x1 - x0, y1 - y0, (s * 0.026).max(2.1), accent);
    } else {
        // Standalone dark terminal tile when the desktop app is not installed.
        let pad = s * 0.08;
        let (x0, y0, x1, y1) = (pad, pad, s - pad, s - pad);
        let r = s * 0.21;
        for y in 0..size {
            let fy = y as f32 + 0.5;
            let t = ((fy - y0) / (y1 - y0)).clamp(0., 1.);
            let fill = [
                (45. * (1. - t) + 20. * t).round() as u8,
                (51. * (1. - t) + 23. * t).round() as u8,
                (64. * (1. - t) + 31. * t).round() as u8,
                255,
            ];
            for x in 0..size {
                let fx = x as f32 + 0.5;
                let d = rounded_sdf(fx, fy, x0, y0, x1, y1, r);
                if d < 1.0 {
                    let p = canvas.get_pixel_mut(x, y);
                    blend(p, fill, 0.5 - d);
                    if d > -2.4 {
                        let rim = (0.5 - d).clamp(0., 1.) * (1. - ((-d - 0.8) / 1.6).clamp(0., 1.));
                        blend(p, [255, 255, 255, 42], rim);
                    }
                }
            }
        }
        let ix = x0 + s * 0.08;
        let iy = y0 + s * 0.11;
        draw_prompt(&mut canvas, ix, iy, (x1 - x0) - s * 0.16, (y1 - y0) - s * 0.22, s * 0.038, accent);
    }
    image::DynamicImage::ImageRgba8(canvas).resize_exact(
        64,
        64,
        image::imageops::FilterType::Lanczos3,
    )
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
        let img = match badge {
            Some(accent) => stamp_cli_badge(load_icon(parent), accent),
            None => load_icon(parent)?.thumbnail(64, 64),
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
