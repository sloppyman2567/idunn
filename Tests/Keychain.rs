#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM, SECURITY};
use support::{TestDir, build_with, write_root};

/// Runs `fixture` with a home folder of its own.
struct Saver {
    dir: TestDir,
    program: PathBuf,
}
impl Saver {
    fn new(fixture: &str, name: &str) -> Option<Self> {
        let source = Path::new(env!("CARGO_MANIFEST_DIR")).join(fixture);
        let dir = TestDir::new(name);
        let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
        let link = ["-syslibroot", &root];
        let libraries = [SECURITY, FOUNDATION, LIBSYSTEM];
        let program = build_with(&dir, &source, &libraries, &["-fobjc-arc", "-O2"], &link)?;
        fs::create_dir(dir.path().join("Home")).expect("create home");
        Some(Self { dir, program })
    }
    fn command(&self, what: &str) -> Command {
        let mut command = Command::new(env!("CARGO_BIN_EXE_idunn"));
        command.arg(&self.program).arg(what);
        command.env("HOME", self.dir.path().join("Home"));
        command
    }
    fn run(&self, what: &str) {
        let output = self.command(what).output().expect("run idunn");
        let text =
            String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(42), "{what}: {text}");
    }
    /// Two of them at once.
    fn run_both(&self, one: &str, other: &str) {
        let mut one = self.command(one).spawn().expect("run idunn");
        self.run(other);
        assert_eq!(one.wait().expect("wait for idunn").code(), Some(42));
    }
    /// The program's file, which nobody else may read.
    fn file(&self, folder: &str) -> PathBuf {
        let folder = self.dir.path().join("Home/Library").join(folder);
        let name = self.program.file_name().unwrap().to_str().unwrap();
        let file = folder.join(format!("{name}.plist"));
        let mode =
            |path: &Path| fs::metadata(path).expect("find file").permissions().mode() & 0o777;
        assert_eq!((mode(&folder), mode(&file)), (0o700, 0o600));
        file
    }
    /// A file that cannot be read is not replaced.
    fn run_broken(&self, folder: &str, what: &str) {
        let file = self.file(folder);
        fs::write(&file, "broken").expect("write file");
        self.run(what);
        assert_eq!(fs::read(&file).expect("read file"), b"broken");
    }
}

#[test]
fn passwords_stay_until_the_next_run() {
    let Some(saver) = Saver::new("Fixtures/Keychain.m", "keychain") else {
        return;
    };
    saver.run("first");
    saver.run("second");
    saver.run_both("left", "right");
    saver.run("count");
    saver.run_broken("Keychains", "broken");
}

#[test]
fn cookies_stay_until_the_next_run() {
    let Some(saver) = Saver::new("Fixtures/Cookies.m", "cookies") else {
        return;
    };
    saver.run("first");
    saver.run("second");
    saver.run_both("left", "right");
    saver.run("count");
    saver.run_broken("Cookies", "none");
}
