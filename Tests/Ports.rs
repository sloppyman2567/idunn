#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use support::{TestDir, build_with_libsystem};

#[test]
fn programs_send_messages_to_ports() {
    let dir = TestDir::new("ports");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Ports.c");
    let Some(program) = build_with_libsystem(&dir, &source) else {
        return;
    };
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}");
}
