use crate::files::{atomic_write, private_dir, regular};
use serde_json::{json, Value};
use std::{
    fs,
    io::{self, Read},
    path::Path,
};

const KEY: &str = "slizmpet-native";

fn definition(command: &str) -> Value {
    let action = json!({"type":"command","command":command,"timeout":5});
    let tool = json!({"matcher":"*","hooks":[action]});
    json!({"enabled":true,"SessionStart":[action],"PreInvocation":[action],
        "PreToolUse":[tool],"PostToolUse":[tool],"PostInvocation":[action],"Stop":[action]})
}

fn read(path: &Path) -> io::Result<Vec<u8>> {
    let mut bytes = vec![];
    match regular(path, fs::OpenOptions::new().read(true)) {
        Ok(file) => file.take(1024 * 1024 + 1).read_to_end(&mut bytes)?,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(b"{}".to_vec()),
        Err(e) => return Err(e),
    };
    if bytes.len() > 1024 * 1024 {
        return Err(io::Error::other("hooks.json 超过 1 MiB"));
    }
    Ok(bytes)
}

// Only manage our exact definition. Never adopt a user-edited command or plugin.
pub fn configure(root: &Path, binary: Option<&[u8]>) -> io::Result<()> {
    let config = root.join("config");
    let dir = root.join("santa-pet");
    for path in [root, &config, &dir] {
        if path.is_symlink() {
            return Err(io::Error::other("请检查配置目录的符号链接"));
        }
    }
    private_dir(&config)?;
    private_dir(&dir)?;
    let lock = regular(
        &dir.join("native.lock"),
        fs::OpenOptions::new().create(true).write(true),
    )?;
    lock.try_lock()?;
    let path = config.join("hooks.json");
    let original = read(&path)?;
    let mut hooks: serde_json::Map<String, Value> = serde_json::from_slice(&original)?;
    let exe = dir.join(format!("slizmpet-hook{}", std::env::consts::EXE_SUFFIX));
    let name = exe
        .to_str()
        .ok_or_else(|| io::Error::other("路径不是 UTF-8"))?;
    if name.contains(['"', '`', '$', '%', '!', '\r', '\n']) || (cfg!(unix) && name.contains('\\')) {
        return Err(io::Error::other("用户目录含特殊字符，请手动配置"));
    }
    let entry = definition(&format!("\"{name}\""));
    if hooks.get(KEY).is_some_and(|v| v != &entry) {
        return Err(io::Error::other(
            "slizmpet-native 已被修改，请检查 hooks.json",
        ));
    }
    if let Some(data) = binary {
        let legacy = config.join("plugins/santa-pet/hooks.json");
        if legacy.try_exists()? || hooks.contains_key("santa-pet") {
            return Err(io::Error::other(
                "请先移走旧 santa-pet 插件或同名 Hook，避免重复上报",
            ));
        }
        if data.is_empty() || exe.is_symlink() || (!hooks.contains_key(KEY) && exe.try_exists()?) {
            return Err(io::Error::other("请检查内置 Hook 或目标文件冲突"));
        }
        atomic_write(&exe, data)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&exe, fs::Permissions::from_mode(0o700))?;
        }
        if hooks.insert(KEY.into(), entry).is_some() {
            return Ok(());
        }
    } else if hooks.remove(KEY).is_none() {
        return Ok(());
    }
    let write = || -> io::Result<()> {
        let mut bytes = serde_json::to_vec_pretty(&hooks)?;
        bytes.push(b'\n');
        if read(&path)? != original {
            return Err(io::Error::other("配置已变更，请重试"));
        }
        atomic_write(&path, &bytes)
    };
    if let Err(err) = write() {
        if binary.is_some() {
            let _ = fs::remove_file(&exe);
        }
        return Err(err);
    }
    if binary.is_none() && exe.try_exists()? {
        fs::remove_file(exe)?;
    }
    Ok(())
}
