use crate::Result;
use std::ptr::{null, null_mut};
use tauri::{App, WebviewWindow};
use windows_sys::Win32::{
    Foundation::{CloseHandle, HWND},
    Graphics::Gdi::*,
    System::Threading::*,
    UI::{
        Input::KeyboardAndMouse::{GetAsyncKeyState, VK_LBUTTON, VK_RBUTTON},
        Shell::{ExtractIconExW, ShellExecuteW},
        WindowsAndMessaging::*,
    },
};

pub fn setup(_: &mut App) -> Result<()> {
    Ok(())
}

pub fn show(window: &WebviewWindow) -> Result<()> {
    // Apply click-through and WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW while still hidden
    // so the window never flashes in Alt+Tab or steals focus on first reveal.
    ignore(window, window.label() == "pet")?;
    let hwnd = window.hwnd()?.0;
    unsafe {
        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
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
    // Tao rebuilds the extended style when toggling click-through.
    window.set_ignore_cursor_events(ignore)?;
    let hwnd = window.hwnd()?.0;
    unsafe {
        let style = GetWindowLongW(hwnd, GWL_EXSTYLE) as u32;
        let desired = style | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW;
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
    name: &'static str,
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
            .is_some_and(|name| name.eq_ignore_ascii_case(search.name))
    {
        search.window = hwnd;
        search.path = path[..n as usize].to_vec();
        search.path.push(0);
        return 0;
    }
    1
}
fn find(agent: &str) -> Option<Search> {
    let name = match agent {
        "Codex" => "Codex.exe",
        "Antigravity" => "Antigravity.exe",
        _ => return None,
    };
    let mut search = Search {
        name,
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
pub fn load_icon(agent: &str) -> Option<image::DynamicImage> {
    let target = find(agent)?;
    unsafe {
        let mut icon = null_mut();
        if ExtractIconExW(target.path.as_ptr(), 0, &mut icon, null_mut(), 1) != 1 || icon.is_null()
        {
            return None;
        }
        let dc = CreateCompatibleDC(null_mut());
        if dc.is_null() {
            DestroyIcon(icon);
            return None;
        }
        let mut info: BITMAPINFO = std::mem::zeroed();
        info.bmiHeader.biSize = std::mem::size_of::<BITMAPINFOHEADER>() as u32;
        info.bmiHeader.biWidth = 32;
        info.bmiHeader.biHeight = -32;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        let mut bits = null_mut();
        let bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &mut bits, null_mut(), 0);
        let mut img = None;
        if !bitmap.is_null() {
            let previous = SelectObject(dc, bitmap);
            let data = std::slice::from_raw_parts_mut(bits.cast::<u8>(), 32 * 32 * 4);
            data.fill(0);
            if DrawIconEx(dc, 0, 0, icon, 32, 32, 0, null_mut(), DI_NORMAL) != 0 {
                GdiFlush();
                for pixel in data.as_chunks_mut::<4>().0 {
                    pixel.swap(0, 2);
                }
                img = image::RgbaImage::from_raw(32, 32, data.to_vec())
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
