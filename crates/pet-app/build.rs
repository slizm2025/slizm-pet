fn main() {
    let out = std::path::PathBuf::from(std::env::var_os("OUT_DIR").unwrap());
    let suffix = if std::env::var("CARGO_CFG_TARGET_OS").unwrap() == "windows" {
        ".exe"
    } else {
        ""
    };
    let hook = out
        .ancestors()
        .nth(4)
        .unwrap()
        .join(format!("hooks/santa-hook{suffix}"));
    println!("cargo:rerun-if-changed={}", hook.display());
    let bytes = match std::fs::read(hook) {
        Ok(data) => data,
        Err(_) if std::env::var("PROFILE").unwrap() == "debug" => vec![],
        Err(e) => panic!("Build pet-hooks with --profile hooks before packaging: {e}"),
    };
    std::fs::write(out.join("native-hook"), bytes).unwrap();
    tauri_build::build()
}
