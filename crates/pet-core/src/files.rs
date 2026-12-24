#[cfg(unix)]
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
#[cfg(windows)]
use std::os::windows::fs::OpenOptionsExt;
use std::{
    fs::{self, File, OpenOptions},
    io::{self, Write},
    path::Path,
    sync::atomic::{AtomicU64, Ordering},
};

pub fn private_dir(dir: &Path) -> io::Result<()> {
    let mut opts = fs::DirBuilder::new();
    #[cfg(unix)]
    opts.mode(0o700);
    opts.recursive(true).create(dir)
}

pub fn regular(path: &Path, opts: &mut OpenOptions) -> io::Result<File> {
    #[cfg(unix)]
    opts.mode(0o600)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    #[cfg(windows)]
    opts.custom_flags(windows_sys::Win32::Storage::FileSystem::FILE_FLAG_OPEN_REPARSE_POINT);
    let file = opts.open(path)?;
    if !file.metadata()?.is_file() {
        return Err(io::Error::other("not a regular file"));
    }
    Ok(file)
}

#[cfg(not(windows))]
pub fn replace(src: &Path, dst: &Path) -> io::Result<()> {
    fs::rename(src, dst)
}

#[cfg(windows)]
pub fn replace(src: &Path, dst: &Path) -> io::Result<()> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::{MoveFileExW, MOVEFILE_REPLACE_EXISTING};
    let wide = |p: &Path| p.as_os_str().encode_wide().chain([0]).collect::<Vec<_>>();
    let (a, b) = (wide(src), wide(dst));
    for delay in [1, 2, 4, 8, 16, 0] {
        if unsafe { MoveFileExW(a.as_ptr(), b.as_ptr(), MOVEFILE_REPLACE_EXISTING) } != 0 {
            return Ok(());
        }
        let e = io::Error::last_os_error();
        if delay == 0 || !matches!(e.raw_os_error(), Some(32 | 5)) {
            return Err(e);
        }
        std::thread::sleep(std::time::Duration::from_millis(delay));
    }
    unreachable!()
}

pub fn atomic_write(path: &Path, data: &[u8]) -> io::Result<()> {
    atomic_write_mode(path, data, 0o600)
}

pub fn atomic_write_mode(path: &Path, data: &[u8], _mode: u32) -> io::Result<()> {
    static NEXT: AtomicU64 = AtomicU64::new(0);
    let name = path.file_name().and_then(|s| s.to_str()).unwrap_or("tmp");
    let temp = path.with_file_name(format!(
        ".{name}.{}.{}.tmp",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    let mut file = regular(&temp, OpenOptions::new().create_new(true).write(true))?;
    #[cfg(unix)]
    let mut result = file.write_all(data);
    #[cfg(not(unix))]
    let result = file.write_all(data);
    #[cfg(unix)]
    if result.is_ok() && _mode != 0o600 {
        use std::os::unix::fs::PermissionsExt;
        result = file.set_permissions(fs::Permissions::from_mode(_mode));
    }
    drop(file);
    let result = result.and_then(|_| replace(&temp, path));
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}
