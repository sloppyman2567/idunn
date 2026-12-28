#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{LIBSQLITE, LIBSYSTEM};
use support::{TestDir, build_with};

#[test]
fn sqlite_keeps_data() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Sqlite.c");
    let dir = TestDir::new("sqlite");
    let Some(program) = build_with(&dir, &source, &[LIBSQLITE, LIBSYSTEM], &["-O1"], &[]) else {
        return;
    };
    let folder = dir.path().join("data");
    std::fs::create_dir(&folder).expect("make a folder");
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(&folder)
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}");
}
