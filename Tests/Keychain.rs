#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM, SECURITY};
use support::{TestDir, build_with, write_root};

#[test]
fn passwords_stay_until_the_next_run() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Keychain.m");
    let dir = TestDir::new("keychain");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let link = ["-syslibroot", &root];
    let libraries = [SECURITY, FOUNDATION, LIBSYSTEM];
    let Some(program) = build_with(&dir, &source, &libraries, &["-fobjc-arc", "-O2"], &link) else {
        return;
    };
    let home = dir.path().join("Home");
    fs::create_dir(&home).expect("create home");
    let command = |what: &str| {
        let mut command = Command::new(env!("CARGO_BIN_EXE_idunn"));
        command.arg(&program).arg(what).env("HOME", &home);
        command
    };
    let run = |what: &str| {
        let output = command(what).output().expect("run idunn");
        let text =
            String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(42), "{what}: {text}");
    };
    run("first");
    run("second");
    let mut other = command("left").spawn().expect("run idunn");
    run("right");
    assert_eq!(other.wait().expect("wait for idunn").code(), Some(42));
    run("count");

    // Nobody else may read them.
    let folder = home.join("Library/Keychains");
    let name = program.file_name().unwrap().to_str().unwrap();
    let file = folder.join(format!("{name}.plist"));
    let mode = |path: &Path| fs::metadata(path).expect("find file").permissions().mode() & 0o777;
    assert_eq!((mode(&folder), mode(&file)), (0o700, 0o600));
    // A file that cannot be read is not replaced.
    fs::write(&file, "broken").expect("write file");
    run("broken");
    assert_eq!(fs::read(&file).expect("read file"), b"broken");
}
