#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use support::TestDir;

/// The program in `Fixtures/Sockets.c` talks to itself, once in translated code and once in
/// the interpreter.
#[test]
fn talks_through_sockets() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Sockets.c");
    let dir = TestDir::new("sockets");
    let Some(program) = support::build_with_libsystem(&dir, &source) else {
        return;
    };
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(dir.path())
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    let errors = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}{errors}");
}
