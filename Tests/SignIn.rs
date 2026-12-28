#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{
    AUTHENTICATION_SERVICES, CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM,
};
use support::{TestDir, become_ios, build_with, write_root};

#[test]
fn signing_in_fails_politely() {
    let dir = TestDir::new("signin");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let Some(program) = build_with(
        &dir,
        &Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/SignIn.m"),
        &[AUTHENTICATION_SERVICES, FOUNDATION, LIBSYSTEM],
        &["-fobjc-arc", "-O2"],
        &["-syslibroot", &root],
    ) else {
        return;
    };
    let run = || {
        let mut command = Command::new(env!("CARGO_BIN_EXE_idunn"));
        let output = command.arg(&program).output().expect("run idunn");
        let text = String::from_utf8_lossy(&output.stdout).into_owned();
        assert_eq!(output.status.code(), Some(42), "{text}");
    };
    run();
    become_ios(&program);
    run();
}
