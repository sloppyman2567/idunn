#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::os::unix::process::ExitStatusExt;
use std::path::Path;
use std::process::Command;

use idunn::system_libraries::{self, CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with};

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
        // The linker looks here for the libraries that Foundation leads to.
        for name in [CORE_FOUNDATION, LIBOBJC] {
            let file = dir.path().join(&name[1..]);
            fs::create_dir_all(file.parent().expect("a folder")).expect("create folder");
            let bytes = system_libraries::find(name).map_or(&[][..], |(_, bytes)| bytes);
            fs::write(file, bytes).expect("write library");
        }
        let link = ["-syslibroot", dir.path().to_str().expect("path")];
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

        let output = run(&[]);
        let text = String::from_utf8_lossy(&output.stderr);
        let message = "uncaught exception 'NSGenericException', reason: 'nobody catches number 7'";
        assert!(text.contains(message), "{text}");
        assert_eq!(output.status.signal(), Some(6));
    }
}
