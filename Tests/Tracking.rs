#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{
    APP_TRACKING_TRANSPARENCY, CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM,
};
use support::{TestDir, become_ios, build_with, write_root};

#[test]
fn nobody_is_tracked() {
    let dir = TestDir::new("tracking");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let Some(program) = build_with(
        &dir,
        &Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Tracking.m"),
        &[APP_TRACKING_TRANSPARENCY, FOUNDATION, LIBSYSTEM],
        &["-fobjc-arc", "-O2"],
        &["-syslibroot", &root],
    ) else {
        return;
    };
    let status = |wanted: &str| {
        let mut command = Command::new(env!("CARGO_BIN_EXE_idunn"));
        let output = command.arg(&program).arg(wanted).output();
        output.expect("run idunn").status.code()
    };
    // Not determined on a Mac, and restricted on iOS.
    assert_eq!(status("0"), Some(42));
    become_ios(&program);
    assert_eq!(status("1"), Some(42));
}
