#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use support::{TestDir, build_with_libsystem};

#[test]
fn programs_wait_for_events() {
    let dir = TestDir::new("kqueue");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Kqueue.c");
    let Some(program) = build_with_libsystem(&dir, &source) else {
        return;
    };
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(dir.path().join("file"))
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}");
}
