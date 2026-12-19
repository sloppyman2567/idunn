#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};

#[test]
fn prints_version() {
    let expected = format!("machcompat {}\n", env!("CARGO_PKG_VERSION"));
    for flag in ["--version", "-V"] {
        let output = Command::new(env!("CARGO_BIN_EXE_machcompat"))
            .arg(flag)
            .output()
            .expect("run machcompat");
        assert!(output.status.success());
        assert_eq!(String::from_utf8_lossy(&output.stdout), expected);
    }
}

#[test]
fn passes_arguments_to_the_guest() {
    // Exit with argc, which is the program path plus the words after it.
    let bytes = support::minimal_macho(&[support::movz_x(16, 1), support::svc(0x80)]);
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("system clock is after the epoch")
        .as_nanos();
    let path = std::env::temp_dir().join(format!("machcompat-cli-{}-{nanos}", std::process::id()));
    fs::write(&path, &bytes).expect("write Mach-O fixture");

    let output = Command::new(env!("CARGO_BIN_EXE_machcompat"))
        .arg(&path)
        .args(["one", "two", "three"])
        .output()
        .expect("run machcompat");
    let _ = fs::remove_file(&path);

    assert_eq!(output.status.code(), Some(4));
}
