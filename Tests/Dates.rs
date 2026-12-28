#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, write_root};

#[test]
fn dates_have_zones_calendars_and_formats() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Dates.m");
    let dir = TestDir::new("dates");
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
            .env("TZ", "America/New_York")
            .output()
            .expect("run idunn");
        let text =
            String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(42), "{level}: {text}");
    }
}
