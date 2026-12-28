#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, write_root};

#[test]
fn settings_stay_until_the_next_run() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Defaults.m");
    let dir = TestDir::new("defaults");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let link = ["-syslibroot", &root];
    let compile = ["-fobjc-arc", "-fobjc-exceptions", "-O2"];
    let libraries = [FOUNDATION, LIBSYSTEM];
    let Some(program) = build_with(&dir, &source, &libraries, &compile, &link) else {
        return;
    };
    let home = dir.path().join("Home");
    std::fs::create_dir(&home).expect("create home");
    let run = |arguments: &[&str]| {
        let mut command = Command::new(env!("CARGO_BIN_EXE_idunn"));
        command.arg(&program).args(arguments).env("HOME", &home);
        let output = command.output().expect("run idunn");
        let text =
            String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(42), "{arguments:?}: {text}");
    };
    run(&["first"]);
    run(&["second", "-level", "5", "-list"]);
    run(&["exit"]);
    run(&["wait"]);
    // Without a bundle, the program's name is that of its settings.
    let name = program.file_name().unwrap().to_str().unwrap();
    let file = home.join(format!("Library/Preferences/{name}.plist"));
    run(&["merge", file.to_str().unwrap()]);
}
