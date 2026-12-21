use pet_core::{Client, Product};

fn classify(product: Product, paths: impl IntoIterator<Item = String>) -> Option<Client> {
    let mut cli = false;
    for path in paths {
        let path = path.to_ascii_lowercase().replace('\\', "/");
        let name = path.rsplit('/').next()?.trim_end_matches(".exe");
        match product {
            Product::Codex => {
                // The desktop bundle itself starts an embedded CLI helper.
                if path.contains("/codex.app/contents/")
                    || path.contains("/chatgpt.app/contents/")
                    || path.contains("/openai.codex_")
                    || path.contains("/codex/resources/")
                    || path.ends_with("/codex/app/codex.exe")
                {
                    return Some(Client::Desktop);
                }
                cli |= name == "codex"
                    || name.starts_with("codex-aarch64-")
                    || name.starts_with("codex-x86_64-");
            }
            Product::Antigravity => {
                if name == "agy" {
                    return Some(Client::Cli);
                }
                if name == "antigravity" || path.contains("/antigravity.app/contents/") {
                    return Some(Client::Desktop);
                }
            }
        }
    }
    cli.then_some(Client::Cli)
}

pub fn detect(product: Product) -> Option<Client> {
    classify(product, ancestors())
}

#[cfg(target_os = "macos")]
fn ancestors() -> impl Iterator<Item = String> {
    let mut pid = unsafe { libc::getppid() };
    std::iter::from_fn(move || unsafe {
        if pid <= 1 {
            return None;
        }
        let mut path = [0u8; 4096];
        let n = libc::proc_pidpath(pid, path.as_mut_ptr().cast(), path.len() as u32);
        let mut info: libc::proc_bsdinfo = std::mem::zeroed();
        let size = std::mem::size_of_val(&info) as i32;
        pid = if libc::proc_pidinfo(
            pid,
            libc::PROC_PIDTBSDINFO,
            0,
            (&mut info as *mut libc::proc_bsdinfo).cast(),
            size,
        ) == size
        {
            info.pbi_ppid as i32
        } else {
            0
        };
        Some(String::from_utf8_lossy(&path[..n.max(0) as usize]).into_owned())
    })
    .take(8)
}

#[cfg(windows)]
fn ancestors() -> Vec<String> {
    use windows_sys::Win32::{
        Foundation::{CloseHandle, INVALID_HANDLE_VALUE},
        System::{Diagnostics::ToolHelp::*, Threading::*},
    };
    let mut parents = std::collections::HashMap::new();
    let mut paths = Vec::new();
    unsafe {
        let snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if snapshot == INVALID_HANDLE_VALUE {
            return paths;
        }
        let mut entry: PROCESSENTRY32W = std::mem::zeroed();
        entry.dwSize = std::mem::size_of_val(&entry) as u32;
        let mut ok = Process32FirstW(snapshot, &mut entry);
        while ok != 0 {
            parents.insert(entry.th32ProcessID, entry.th32ParentProcessID);
            ok = Process32NextW(snapshot, &mut entry);
        }
        CloseHandle(snapshot);
        let mut pid = std::process::id();
        for _ in 0..8 {
            let Some(parent) = parents.remove(&pid) else {
                break;
            };
            pid = parent;
            let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
            if process.is_null() {
                continue;
            }
            let mut buf = [0u16; 4096];
            let mut n = buf.len() as u32;
            if QueryFullProcessImageNameW(process, 0, buf.as_mut_ptr(), &mut n) != 0 {
                paths.push(String::from_utf16_lossy(&buf[..n as usize]));
            }
            CloseHandle(process);
        }
    }
    paths
}

#[cfg(not(any(windows, target_os = "macos")))]
fn ancestors() -> impl Iterator<Item = String> {
    std::iter::empty()
}

#[test]
fn embedded_is_not_a_terminal() {
    assert_eq!(classify(Product::Codex,["/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex".into()]),Some(Client::Desktop));
    assert_eq!(
        classify(Product::Codex, [r"C:\Tools\codex.exe".into()]),
        Some(Client::Cli)
    );
    assert_eq!(
        classify(
            Product::Codex,
            [r"C:\Program Files\WindowsApps\OpenAI.Codex_1\app\Codex.exe".into()]
        ),
        Some(Client::Desktop)
    );
    assert_eq!(
        classify(Product::Antigravity, ["/bin/agy".into()]),
        Some(Client::Cli)
    );
}
