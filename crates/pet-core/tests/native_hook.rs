use pet_core::native_hook::configure;
use std::fs;

#[test]
fn install_update_remove_and_conflicts() {
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path().join("home with spaces");
    let config = root.join("config/hooks.json");
    let legacy = root.join("config/plugins/santa-pet/hooks.json");
    fs::create_dir_all(legacy.parent().unwrap()).unwrap();
    let original = serde_json::json!({"other":{"enabled":false}});
    fs::write(&config, original.to_string()).unwrap();
    fs::write(&legacy, "{}").unwrap();
    assert!(configure(&root, Some(b"one")).is_err());
    fs::remove_file(legacy).unwrap();
    configure(&root, Some(b"one")).unwrap();
    configure(&root, Some(b"two")).unwrap();
    let read = || serde_json::from_slice::<serde_json::Value>(&fs::read(&config).unwrap()).unwrap();
    let data = read();
    assert_eq!(data["other"], original["other"]);
    let cmd = data["slizmpet-native"]["PreToolUse"][0]["hooks"][0]["command"]
        .as_str()
        .unwrap();
    let exe = std::path::Path::new(cmd.trim_matches('"'));
    assert_eq!(fs::read(exe).unwrap(), b"two");
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(fs::metadata(exe).unwrap().permissions().mode() & 0o777, 0o700);
    }
    configure(&root, None).unwrap();
    configure(&root, None).unwrap();
    assert_eq!(read(), original);
    assert!(!exe.exists());
    for text in ["{", "[]", r#"{"slizmpet-native":{"custom":true}}"#] {
        fs::write(&config, text).unwrap();
        assert!(configure(&root, Some(b"new")).is_err());
        assert!(configure(&root, None).is_err());
        assert_eq!(fs::read_to_string(&config).unwrap(), text);
    }
}
