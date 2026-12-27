#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::Path;
use std::process::{Command, Output};

use idunn::system_libraries::{self, CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM};
use support::{TestDir, build_with, run_tool, write_root};

/// `Fixtures/Missing.m` with its library, which is deleted after linking.
fn build(dir: &TestDir) -> Option<std::path::PathBuf> {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Missing.m");
    let root = write_root(dir, &[CORE_FOUNDATION, LIBOBJC]);
    let own = [FOUNDATION, LIBSYSTEM];
    // Written by `build_with` too, but the library needs them first.
    let files = own.map(|name| dir.path().join(name.rsplit('/').next().expect("a name")));
    for (name, file) in own.iter().zip(&files) {
        fs::write(file, system_libraries::find(name)?.1).expect("write library");
    }
    let (object, library) = (dir.path().join("Gone.o"), dir.path().join("libGone.dylib"));
    run_tool(
        Command::new("clang")
            .args(["--target=arm64-apple-macos14", "-mcpu=generic+lse"])
            .args(["-nostdlib", "-ffreestanding", "-fobjc-arc", "-DGONE", "-c"])
            .arg(&source)
            .arg("-o")
            .arg(&object),
    );
    run_tool(
        Command::new("ld64.lld")
            .args(["-arch", "arm64", "-dylib", "-syslibroot", &root])
            .args(["-platform_version", "macos", "14.0", "14.0"])
            .args(["-install_name", "/gone/libGone.dylib", "-o"])
            .arg(&library)
            .arg(&object)
            .args(&files),
    );
    let link = [
        "-syslibroot",
        &root,
        library.to_str().expect("a UTF-8 path"),
    ];
    let program = build_with(dir, &source, &own, &["-fobjc-arc", "-O2"], &link);
    fs::remove_file(library).expect("remove library");
    program
}

fn run(program: &Path, options: &[&str]) -> (Output, String) {
    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .args(options)
        .arg(program)
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stderr).into_owned();
    (output, text)
}

#[test]
fn a_program_goes_on_without_its_library() {
    if !support::tool_available("clang") || !support::tool_available("ld64.lld") {
        eprintln!("skipped: clang or ld64.lld is not installed");
        return;
    }
    let dir = TestDir::new("missing");
    let program = build(&dir).expect("clang and lld are there");

    let (output, text) = run(&program, &["--stub-missing"]);
    assert_eq!(output.status.code(), Some(42), "{text}");
    for name in [
        "_gone_function (libGone.dylib)",
        "_gone_number (libGone.dylib)",
        "_gone_weak (libGone.dylib)",
        "+[GoneView sharedView]",
        "-[GoneView initWithNumber:]",
        "-[GoneView setTitle:]",
    ] {
        let line = format!("idunn: missing: {name}\n");
        assert_eq!(text.matches(&line).count(), 1, "{name}: {text}");
    }

    let (output, text) = run(&program, &["--allow-missing"]);
    assert_eq!(output.status.code(), Some(1));
    assert!(text.contains("the program used _gone_function"), "{text}");
    let (output, text) = run(&program, &[]);
    assert_eq!(output.status.code(), Some(1));
    assert!(
        text.contains("library /gone/libGone.dylib not found"),
        "{text}"
    );
}
