#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, write_root};

#[test]
fn queues_groups_timers_and_the_main_queue() {
    let dir = TestDir::new("dispatch");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Dispatch.m");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let libraries = [FOUNDATION, LIBSYSTEM];
    let options = ["-fobjc-arc", "-O1"];
    let link = ["-syslibroot", &root];
    let Some(program) = build_with(&dir, &source, &libraries, &options, &link) else {
        return;
    };
    for argument in ["", "main", "fork"] {
        let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .arg(argument)
            .output()
            .expect("run idunn");
        let text =
            String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(42), "{argument}: {text}");
    }
}
