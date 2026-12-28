#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, write_root};

#[test]
fn objects_go_into_archives_and_back() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Archives.m");
    let dir = TestDir::new("archives");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let link = ["-syslibroot", &root];
    let libraries = [FOUNDATION, LIBSYSTEM];
    for level in ["-O0", "-O2"] {
        let compile = ["-fobjc-arc", "-fobjc-exceptions", level];
        let Some(program) = build_with(&dir, &source, &libraries, &compile, &link) else {
            return;
        };
        let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .arg(dir.path())
            .output()
            .expect("run idunn");
        let text =
            String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(42), "{level}: {text}");
    }
}
