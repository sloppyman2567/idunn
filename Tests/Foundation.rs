#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::os::unix::process::ExitStatusExt;
use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, write_root};

#[test]
fn runs_a_foundation_program() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Foundation.m");
    // Everything comes through Foundation, which leads to CoreFoundation, or
    // some of it from there, as in programs that Xcode built.
    let variants = [
        ("-O2", &[FOUNDATION, LIBSYSTEM][..]),
        ("-O0", &[CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM]),
    ];
    for (optimization, libraries) in variants {
        let dir = TestDir::new("foundation");
        let compile = ["-fobjc-arc", "-fobjc-exceptions", optimization];
        let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
        let link = ["-syslibroot", &root];
        let Some(program) = build_with(&dir, &source, libraries, &compile, &link) else {
            return;
        };
        let folder = dir.path().join("Folder");
        fs::create_dir(&folder).expect("create folder");
        let folder = folder.canonicalize().expect("find folder");
        let run = |arguments: &[&Path]| {
            Command::new(env!("CARGO_BIN_EXE_idunn"))
                .arg(&program)
                .args(arguments)
                .output()
                .expect("run idunn")
        };
        let output = run(&[&folder]);
        let text =
            String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(42), "{optimization}: {text}");
        let messages = text.matches("*** -[NSLock unlock]: lock (<NSLock: 0x");
        assert_eq!(messages.count(), 1, "{text}");
        assert!(text.contains("'mine') unlocked when not locked"), "{text}");

        let output = run(&[]);
        let text = String::from_utf8_lossy(&output.stderr);
        let message = "uncaught exception 'NSGenericException', reason: 'nobody catches number 7'";
        assert!(text.contains(message), "{text}");
        assert_eq!(output.status.signal(), Some(6));
    }
}
