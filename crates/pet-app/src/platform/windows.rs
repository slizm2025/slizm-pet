use crate::Result;
use std::path::{Path, PathBuf};
use std::ptr::{null, null_mut};
use std::sync::atomic::{AtomicIsize, Ordering};
use tauri::{App, WebviewWindow};
use windows_sys::Win32::{
    Foundation::{CloseHandle, GetLastError, ERROR_ALREADY_EXISTS, ERROR_SUCCESS, HWND},
    Graphics::Gdi::*,
    System::{Registry::*, Threading::*},
    UI::{
        Input::KeyboardAndMouse::{GetAsyncKeyState, VK_LBUTTON, VK_RBUTTON},
        Shell::{ExtractIconExW, ShellExecuteW},
        WindowsAndMessaging::*,
    },
};

static INSTANCE_MUTEX: AtomicIsize = AtomicIsize::new(0);

pub fn setup(_: &mut App) -> Result<()> {
    if cfg!(feature = "probe")
        && std::env::args().any(|arg| matches!(arg.as_str(), "--probe" | "--probe-panels"))
    {
        return Ok(());
    }
    let name: Vec<u16> = "Local\\SlizmPetPreview.SingleInstance\0"
        .encode_utf16()
        .collect();
    unsafe {
        let handle = CreateMutexW(null(), 0, name.as_ptr());
        if !handle.is_null() {
            if GetLastError() == ERROR_ALREADY_EXISTS {
                CloseHandle(handle);
                std::process::exit(0);
            }
            INSTANCE_MUTEX.store(handle as isize, Ordering::SeqCst);
        }
    }
    Ok(())
}

pub fn show(window: &WebviewWindow) -> Result<()> {
    // Keep Tao's WindowFlags::VISIBLE in sync via window.show() so later style updates
    // never hide the window, while preserving WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW.
    let click_through = window.label() == "pet";
    ignore(window, click_through)?;
    window.show()?;
    ignore(window, click_through)?;
    let hwnd = window.hwnd()?.0;
    unsafe {
        if SetWindowPos(
            hwnd,
            HWND_TOPMOST,
            0,
            0,
            0,
            0,
            SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED,
        ) == 0
        {
            return Err(std::io::Error::last_os_error().into());
        }
    }
    Ok(())
}

pub fn ignore(window: &WebviewWindow, ignore: bool) -> Result<()> {
    // Toggle WS_EX_TRANSPARENT | WS_EX_LAYERED directly instead of calling Tao's
    // set_ignore_cursor_events, which rebuilds GWL_STYLE/GWL_EXSTYLE and strips
    // WS_EX_TOOLWINDOW or hides the window if WindowFlags::VISIBLE drifts.
    let hwnd = window.hwnd()?.0;
    unsafe {
        let style = GetWindowLongW(hwnd, GWL_EXSTYLE) as u32;
        let mut desired = (style | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW) & !WS_EX_APPWINDOW;
        if ignore {
            desired |= WS_EX_TRANSPARENT | WS_EX_LAYERED;
        } else {
            desired &= !(WS_EX_TRANSPARENT | WS_EX_LAYERED);
        }
        if style != desired {
            SetWindowLongW(hwnd, GWL_EXSTYLE, desired as i32);
            if GetWindowLongW(hwnd, GWL_EXSTYLE) as u32 != desired {
                return Err(std::io::Error::last_os_error().into());
            }
            if SetWindowPos(
                hwnd,
                null_mut(),
                0,
                0,
                0,
                0,
                SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED,
            ) == 0
            {
                return Err(std::io::Error::last_os_error().into());
            }
        }
    }
    Ok(())
}

pub fn place(window: &WebviewWindow, x: i32, y: i32, width: i32, height: i32) -> Result<()> {
    let hwnd = window.hwnd()?.0;
    unsafe {
        if SetWindowPos(
            hwnd,
            null_mut(),
            x,
            y,
            width,
            height,
            SWP_NOACTIVATE | SWP_NOZORDER,
        ) == 0
        {
            return Err(std::io::Error::last_os_error().into());
        }
    }
    Ok(())
}

pub fn primary_button_down() -> bool {
    unsafe {
        let vk = if GetSystemMetrics(SM_SWAPBUTTON) != 0 {
            VK_RBUTTON
        } else {
            VK_LBUTTON
        };
        GetAsyncKeyState(vk as i32) < 0
    }
}

pub fn destroy(window: &WebviewWindow) -> Result<()> {
    window.destroy()?;
    Ok(())
}

#[derive(Default)]
struct Search {
    names: &'static [&'static str],
    window: HWND,
    path: Vec<u16>,
}

unsafe extern "system" fn visit(hwnd: HWND, param: isize) -> i32 {
    if IsWindowVisible(hwnd) == 0 || !GetWindow(hwnd, GW_OWNER).is_null() {
        return 1;
    }
    let search = &mut *(param as *mut Search);
    let mut pid = 0;
    GetWindowThreadProcessId(hwnd, &mut pid);
    let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
    if process.is_null() {
        return 1;
    }
    let mut path = [0u16; 4096];
    let mut n = path.len() as u32;
    let ok = QueryFullProcessImageNameW(process, 0, path.as_mut_ptr(), &mut n);
    CloseHandle(process);
    if ok != 0
        && String::from_utf16_lossy(&path[..n as usize])
            .rsplit('\\')
            .next()
            .is_some_and(|name| search.names.iter().any(|want| name.eq_ignore_ascii_case(want)))
    {
        search.window = hwnd;
        search.path = path[..n as usize].to_vec();
        search.path.push(0);
        return 0;
    }
    1
}
fn find(agent: &str) -> Option<Search> {
    let names: &[&str] = match agent {
        "Codex" => &["Codex.exe", "ChatGPT.exe"],
        "Antigravity" => &["Antigravity.exe"],
        _ => return None,
    };
    let mut search = Search {
        names,
        ..Default::default()
    };
    // EnumWindows calls visit synchronously and never retains this pointer.
    unsafe {
        EnumWindows(Some(visit), (&mut search as *mut Search) as isize);
    }
    (!search.window.is_null()).then_some(search)
}
pub fn focus(task: &pet_core::sessions::Task) -> bool {
    let Some(target) = find(task.agent) else {
        return false;
    };
    unsafe {
        if let Some(link) = task.deep_link() {
            let url: Vec<_> = link.encode_utf16().chain([0]).collect();
            if ShellExecuteW(
                null_mut(),
                null(),
                url.as_ptr(),
                null(),
                null(),
                SW_SHOWNORMAL,
            ) as isize
                > 32
            {
                return true;
            }
        }
        if IsIconic(target.window) != 0 {
            ShowWindowAsync(target.window, SW_RESTORE);
        }
        SetForegroundWindow(target.window) != 0
    }
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}

fn appx_package_root(prefix: &str) -> Option<PathBuf> {
    let subkey = wide("Software\\Classes\\Local Settings\\Software\\Microsoft\\Windows\\CurrentVersion\\AppModel\\Repository\\Packages");
    let value_name = wide("PackageRootFolder");
    let mut root_key: HKEY = null_mut();
    unsafe {
        if RegOpenKeyExW(
            HKEY_CURRENT_USER,
            subkey.as_ptr(),
            0,
            KEY_READ,
            &mut root_key,
        ) != ERROR_SUCCESS
        {
            return None;
        }
        let mut found = None;
        let mut index = 0u32;
        let mut name_buf = [0u16; 256];
        loop {
            let mut len = name_buf.len() as u32;
            let status = RegEnumKeyExW(
                root_key,
                index,
                name_buf.as_mut_ptr(),
                &mut len,
                null_mut(),
                null_mut(),
                null_mut(),
                null_mut(),
            );
            if status != ERROR_SUCCESS {
                break;
            }
            index += 1;
            let name = String::from_utf16_lossy(&name_buf[..len as usize]);
            if !name.starts_with(prefix) {
                continue;
            }
            let mut bytes = 0u32;
            let mut kind = 0u32;
            if RegGetValueW(
                root_key,
                name_buf.as_ptr(),
                value_name.as_ptr(),
                RRF_RT_REG_SZ,
                &mut kind,
                null_mut(),
                &mut bytes,
            ) == ERROR_SUCCESS
                && bytes >= 2
            {
                let mut data = vec![0u16; (bytes as usize) / 2];
                if RegGetValueW(
                    root_key,
                    name_buf.as_ptr(),
                    value_name.as_ptr(),
                    RRF_RT_REG_SZ,
                    &mut kind,
                    data.as_mut_ptr().cast(),
                    &mut bytes,
                ) == ERROR_SUCCESS
                {
                    let trimmed = data.split(|&c| c == 0).next().unwrap_or(&[]);
                    let dir = PathBuf::from(String::from_utf16_lossy(trimmed));
                    if dir.is_dir() {
                        found = Some(dir);
                        break;
                    }
                }
            }
        }
        RegCloseKey(root_key);
        found
    }
}

fn load_codex_icon() -> Option<image::DynamicImage> {
    let root = appx_package_root("OpenAI.Codex_")?;
    for rel in [
        "assets\\Square44x44Logo.targetsize-96_altform-unplated.png",
        "assets\\Square44x44Logo.scale-200.png",
        "assets\\Square44x44Logo.targetsize-64_altform-unplated.png",
    ] {
        let path = root.join(rel);
        if let Ok(glyph) = image::open(&path) {
            // Frame the white OpenAI blossom onto Codex's AppxManifest blue (#3143FF) squircle
            // to match macOS icon-codex-light.png.
            return Some(super::squircle_tile(
                glyph,
                [66, 84, 255],
                [41, 58, 232],
                [255, 255, 255, 42],
                0.15,
            ));
        }
    }
    None
}

fn extract_exe_icon(path: &[u16]) -> Option<image::DynamicImage> {
    const DIM: i32 = 64;
    unsafe {
        let mut icon: HICON = null_mut();
        let mut id = 0u32;
        if PrivateExtractIconsW(path.as_ptr(), 0, DIM, DIM, &mut icon, &mut id, 1, 0) != 1
            || icon.is_null()
        {
            icon = null_mut();
            if ExtractIconExW(path.as_ptr(), 0, &mut icon, null_mut(), 1) != 1 || icon.is_null() {
                return None;
            }
        }
        let dc = CreateCompatibleDC(null_mut());
        if dc.is_null() {
            DestroyIcon(icon);
            return None;
        }
        let mut info: BITMAPINFO = std::mem::zeroed();
        info.bmiHeader.biSize = std::mem::size_of::<BITMAPINFOHEADER>() as u32;
        info.bmiHeader.biWidth = DIM;
        info.bmiHeader.biHeight = -DIM;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        let mut bits = null_mut();
        let bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &mut bits, null_mut(), 0);
        let mut img = None;
        if !bitmap.is_null() {
            let previous = SelectObject(dc, bitmap);
            let len = (DIM as usize) * (DIM as usize) * 4;
            let data = std::slice::from_raw_parts_mut(bits.cast::<u8>(), len);
            data.fill(0);
            if DrawIconEx(dc, 0, 0, icon, DIM, DIM, 0, null_mut(), DI_NORMAL) != 0 {
                GdiFlush();
                for pixel in data.as_chunks_mut::<4>().0 {
                    pixel.swap(0, 2);
                }
                img = image::RgbaImage::from_raw(DIM as u32, DIM as u32, data.to_vec())
                    .map(image::DynamicImage::ImageRgba8);
            }
            SelectObject(dc, previous);
            DeleteObject(bitmap);
        }
        DeleteDC(dc);
        DestroyIcon(icon);
        img
    }
}

fn installed_antigravity_exe() -> Option<Vec<u16>> {
    let base = std::env::var_os("LOCALAPPDATA")?;
    for rel in [
        "Programs\\Antigravity\\Antigravity.exe",
        "Programs\\Antigravity IDE\\Antigravity.exe",
    ] {
        let p = Path::new(&base).join(rel);
        if p.is_file() {
            return Some(wide(&p.to_string_lossy()));
        }
    }
    None
}

pub fn load_icon(agent: &str) -> Option<image::DynamicImage> {
    if agent == "Codex" {
        if let Some(img) = load_codex_icon() {
            return Some(img);
        }
    }
    let path = find(agent)
        .map(|s| s.path)
        .or_else(|| (agent == "Antigravity").then(installed_antigravity_exe).flatten())?;
    let raw = extract_exe_icon(&path)?;
    if agent == "Antigravity" {
        // Frame the bare Windows rainbow 'A' glyph onto a macOS-style white squircle tile.
        return Some(super::squircle_tile(
            raw,
            [255, 255, 255],
            [242, 244, 248],
            [32, 35, 45, 28],
            0.13,
        ));
    }
    Some(raw)
}
