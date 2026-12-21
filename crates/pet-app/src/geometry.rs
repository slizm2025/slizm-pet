use std::time::Instant;
use tauri::{Monitor, PhysicalPosition, WebviewWindow};

pub const SIDE: f64 = 188.;
pub type Point = PhysicalPosition<f64>;

// Tao reports macOS cursor pixels at primary scale, but window/monitor pixels
// at their own scales. Work in desktop points on macOS and pixels on Windows.
fn divisor(scale: f64) -> f64 {
    if cfg!(target_os = "macos") {
        scale
    } else {
        1.
    }
}

pub fn cursor(w: &WebviewWindow) -> tauri::Result<Point> {
    let p = w.cursor_position()?;
    #[cfg(target_os = "macos")]
    if let Some(m) = w.primary_monitor()? {
        return Ok(Point::new(p.x / m.scale_factor(), p.y / m.scale_factor()));
    }
    Ok(p)
}

#[derive(Clone, Copy, Debug)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub fn window(w: &WebviewWindow) -> tauri::Result<Self> {
        let d = divisor(w.scale_factor()?);
        let pos = w.outer_position()?;
        let size = w.outer_size()?;
        Ok(Self {
            x: pos.x as f64 / d,
            y: pos.y as f64 / d,
            width: size.width as f64 / d,
            height: size.height as f64 / d,
        })
    }

    fn monitor(m: &Monitor, work: bool) -> Self {
        let (p, s) = if work {
            (&m.work_area().position, &m.work_area().size)
        } else {
            (m.position(), m.size())
        };
        let d = divisor(m.scale_factor());
        Self {
            x: p.x as f64 / d,
            y: p.y as f64 / d,
            width: s.width as f64 / d,
            height: s.height as f64 / d,
        }
    }

    pub fn cell(self, p: Point) -> Option<usize> {
        let x = (p.x - self.x) / self.width;
        let y = (p.y - self.y) / self.height;
        if !(0.0..1.0).contains(&x) || !(0.0..1.0).contains(&y) {
            return None;
        }
        Some((y * 64.) as usize * 64 + (x * 64.) as usize)
    }

    pub fn center(self) -> Point {
        Point::new(self.x + self.width / 2., self.y + self.height / 2.)
    }

    pub fn clamp(self, mut frame: Rect) -> Rect {
        frame.x = frame
            .x
            .clamp(self.x, self.x + (self.width - frame.width).max(0.));
        frame.y = frame
            .y
            .clamp(self.y, self.y + (self.height - frame.height).max(0.));
        frame
    }

    pub fn dock(self, frame: Rect, pointer: Point, scale: f64) -> Option<Rect> {
        let reach = frame.width * 0.25 + 20. * scale;
        let width = 72. * scale;
        let height = 84. * scale;
        let right = self.x + self.width;
        let x = if frame.center().x <= self.x + reach || pointer.x <= self.x + 12. * scale {
            self.x
        } else if frame.center().x >= right - reach || pointer.x >= right - 12. * scale {
            right - width
        } else {
            return None;
        };
        Some(self.clamp(Rect {
            x,
            y: frame.center().y - height / 2.,
            width,
            height,
        }))
    }

    pub fn place(self, w: &WebviewWindow, scale: f64) -> crate::Result<()> {
        #[cfg(target_os = "macos")]
        {
            w.set_size(tauri::LogicalSize::new(
                self.width / scale,
                self.height / scale,
            ))?;
            move_to(w, Point::new(self.x, self.y))?;
            Ok(())
        }
        #[cfg(windows)]
        {
            let _ = scale;
            crate::platform::place(
                w,
                self.x.round() as i32,
                self.y.round() as i32,
                self.width.round() as i32,
                self.height.round() as i32,
            )
        }
    }

    pub fn bubble(self, pet: Rect, count: usize, scale: f64) -> Rect {
        let width = 244. * scale;
        let height = (10. + 36. * count as f64) * scale;
        let gap = 4. * scale;
        let above = pet.y - height - gap;
        self.clamp(Rect {
            x: pet.center().x - width / 2.,
            y: if above >= self.y {
                above
            } else {
                pet.y + pet.height + gap
            },
            width,
            height,
        })
    }
}

pub fn work_area(w: &WebviewWindow, p: Point) -> tauri::Result<(Rect, f64)> {
    let m = w
        .available_monitors()?
        .into_iter()
        .find(|m| Rect::monitor(m, false).cell(p).is_some())
        .or(w.current_monitor()?)
        .ok_or_else(|| std::io::Error::other("no monitor"))?;
    Ok((
        Rect::monitor(&m, true),
        m.scale_factor() / divisor(m.scale_factor()),
    ))
}

pub fn move_to(w: &WebviewWindow, p: Point) -> tauri::Result<()> {
    #[cfg(target_os = "macos")]
    return w.set_position(tauri::LogicalPosition::new(p.x.round(), p.y.round()));
    #[cfg(windows)]
    w.set_position(p.cast::<i32>())
}

pub struct Drag {
    pub start: Point,
    pub frame: Rect,
    pub moved: bool,
    pub up_since: Option<Instant>,
}

impl Drag {
    pub fn at(&mut self, p: Point, width: f64) -> Option<Rect> {
        let ratio = width / self.frame.width;
        self.moved |=
            (p.x - self.start.x).hypot(p.y - self.start.y) > 2.5 * self.frame.width / SIDE;
        self.moved.then_some(Rect {
            x: p.x - (self.start.x - self.frame.x) * ratio,
            y: p.y - (self.start.y - self.frame.y) * ratio,
            width,
            height: width,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const LEFT: Rect = Rect {
        x: -1920.,
        y: 40.,
        width: 1920.,
        height: 1040.,
    };
    const PET: Rect = Rect {
        x: -800.,
        y: 50.,
        width: SIDE,
        height: SIDE,
    };

    #[test]
    fn mask_bounds() {
        assert_eq!(PET.cell(Point::new(-800., 50.)), Some(0));
        assert_eq!(PET.cell(Point::new(-613., 237.)), Some(4095));
        assert_eq!(PET.cell(Point::new(-612., 238.)), None);
    }
    #[test]
    fn edges_on_secondary_screen() {
        assert!(LEFT.dock(PET, PET.center(), 1.).is_none());
        assert_eq!(
            LEFT.dock(PET, Point::new(-1910., 100.), 1.).unwrap().x,
            -1920.
        );
        let dock = LEFT
            .dock(
                Rect {
                    x: -200.,
                    y: 1010.,
                    ..PET
                },
                Point::new(-18., 1050.),
                2.,
            )
            .unwrap();
        assert_eq!((dock.x, dock.y), (-144., 912.));
    }
    #[test]
    fn drag_keeps_grip_when_scale_changes() {
        let mut drag = Drag {
            start: PET.center(),
            frame: PET,
            moved: false,
            up_since: None,
        };
        assert!(drag.at(Point::new(-705., 145.), SIDE).is_none());
        let p = Point::new(200., 350.);
        assert_eq!(drag.at(p, SIDE * 1.5).unwrap().center(), p);
        assert_eq!(drag.at(PET.center(), SIDE).unwrap().x, PET.x);
    }
    #[test]
    fn bubble_flips_and_clamps() {
        let b = LEFT.bubble(Rect { x: -100., ..PET }, 4, 1.5);
        assert_eq!(b.x + b.width, 0.);
        assert!(b.y >= PET.y + PET.height);
        let b = LEFT.bubble(
            Rect {
                x: -1920.,
                y: 800.,
                ..PET
            },
            1,
            1.,
        );
        assert_eq!(b.x, LEFT.x);
        assert!(b.y + b.height < 800.);
    }
}
