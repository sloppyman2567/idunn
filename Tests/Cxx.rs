#[path = "Support/mod.rs"]
mod support;

use std::path::{Path, PathBuf};
use std::process::Command;

use idunn::system_libraries::{self, LIBCXX, LIBCXXABI, LIBSYSTEM};
use support::{TestDir, run_tool, tool_available, write_root};

/// Compile `Fixtures/Cxx.cpp` with the headers of our libc++.
fn compile(dir: &TestDir, name: &str, options: &[&str]) -> PathBuf {
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let object = dir.path().join(format!("{name}.o"));
    run_tool(
        Command::new("clang")
            .args(["--target=arm64-apple-macos14", "-mcpu=generic+lse"])
            .args(["-std=c++20", "-O1", "-nostdinc++", "-nostdlibinc", "-c"])
            .arg("-I")
            .arg(root.join("Source/Libraries/LibCxx/Config"))
            .arg("-I")
            .arg(root.join("External/libcxx/include"))
            .arg("-idirafter")
            .arg(root.join("Source/Libraries/LibCxx/Include"))
            .args(options)
            .arg(root.join("Fixtures/Cxx.cpp"))
            .arg("-o")
            .arg(&object),
    );
    object
}

fn link(dir: &TestDir, root: &str, options: &[&str], inputs: &[&Path], file: &Path) {
    run_tool(
        Command::new("ld64.lld")
            .args(["-arch", "arm64", "-syslibroot", root])
            .args(["-platform_version", "macos", "14.0", "14.0"])
            .args(options)
            .arg("-o")
            .arg(file)
            .args(inputs)
            .args([LIBCXX, LIBSYSTEM].map(|name| dir.path().join(&name[1..]))),
    );
}

#[test]
fn runs_a_cxx_program() {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        eprintln!("skipped: clang or ld64.lld is not installed");
        return;
    }
    if system_libraries::find(LIBCXX).is_none() {
        eprintln!("skipped: External/libcxx is empty");
        return;
    }
    let dir = TestDir::new("cxx");
    let root = write_root(&dir, &[LIBCXX, LIBCXXABI, LIBSYSTEM]);
    let library = dir.path().join("libShape.dylib");
    let object = compile(&dir, "Shape", &["-DLIBRARY"]);
    let name = library.to_str().expect("path");
    let options = ["-dylib", "-install_name", name];
    link(&dir, &root, &options, &[&object], &library);
    let program = dir.path().join("Program");
    let object = compile(&dir, "Program", &[]);
    let inputs: [&Path; 2] = [&object, &library];
    link(&dir, &root, &["-e", "_main"], &inputs, &program);

    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(dir.path())
        .output()
        .expect("run idunn");
    let text = String::from_utf8_lossy(&output.stdout);
    let errors = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(42), "{text}{errors}");
    assert_eq!(text, "cout 1.25\nwcout\n");
}
