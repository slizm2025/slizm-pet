fn main() {
    #[cfg(not(feature = "isolated"))]
    if let Some(arg @ ("--install" | "--uninstall")) = std::env::args().nth(1).as_deref() {
        if let Err(error) = manage(arg == "--install") {
            eprintln!("{error}");
            std::process::exit(1);
        }
        return;
    }
    pet_hooks::observe(pet_core::Product::Antigravity);
}

#[cfg(not(feature = "isolated"))]
fn manage(install: bool) -> std::io::Result<()> {
    let root = std::env::home_dir()
        .ok_or_else(|| std::io::Error::other("找不到用户目录"))?
        .join(".gemini");
    let data = install
        .then(|| std::fs::read(std::env::current_exe()?))
        .transpose()?;
    pet_core::native_hook::configure(&root, data.as_deref())
}
