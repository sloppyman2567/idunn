#[path = "Support/mod.rs"]
mod support;

use std::os::unix::fs::MetadataExt;
use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, write_root};

#[test]
fn files_are_copied_moved_and_described() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/FileManager.m");
    let dir = TestDir::new("file_manager");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let link = ["-syslibroot", &root];
    let libraries = [FOUNDATION, LIBSYSTEM];
    for level in ["-O0", "-O2"] {
        let compile = ["-fobjc-arc", "-fobjc-exceptions", level];
        let Some(program) = build_with(&dir, &source, &libraries, &compile, &link) else {
            return;
        };
        let folder = dir.path().join(format!("files{level}"));
        std::fs::create_dir(&folder).expect("make a folder");
        let mut command = Command::new(env!("CARGO_BIN_EXE_idunn"));
        command.arg(&program).arg(&folder);
        // Moving to another file system is a copy.
        let other =
            Path::new("/dev/shm").join(format!("idunn-files-{}{level}", std::process::id()));
        let device = |path: &Path| std::fs::metadata(path).ok().map(|facts| facts.dev());
        if device(Path::new("/dev/shm")).is_some_and(|other| Some(other) != device(dir.path()))
            && std::fs::create_dir(&other).is_ok()
        {
            command.arg(&other);
        } else {
            println!("skipped: moving to another file system, because /dev/shm is none");
        }
        let output = command.output();
        let _ = std::fs::remove_dir_all(&other);
        let output = output.expect("run idunn");
        let text =
            String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(42), "{level}: {text}");
    }
}
