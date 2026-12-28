#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, write_root};

#[test]
fn tasks_start_programs_and_talk_with_them() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Task.m");
    let dir = TestDir::new("task");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let link = ["-syslibroot", &root];
    let libraries = [FOUNDATION, LIBSYSTEM];
    let compile = ["-fobjc-arc", "-fobjc-exceptions"];
    let Some(program) = build_with(&dir, &source, &libraries, &compile, &link) else {
        return;
    };
    let folder = dir.path().join("work");
    std::fs::create_dir(&folder).expect("make a folder");
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(&program)
        .arg(&folder)
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}");
}
