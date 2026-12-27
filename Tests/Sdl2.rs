#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::Path;
use std::process::Command;

use idunn::host_sdl::HostSdl;
use idunn::system_libraries::{self, LIBSYSTEM};
use support::{TestDir, run_tool, tool_available};

#[test]
fn runs_a_program_with_sdl2() {
    if !tool_available("clang") || !tool_available("ld64.lld") {
        eprintln!("skipping SDL2 test: clang or ld64.lld is not installed");
        return;
    }
    if let Err(error) = HostSdl::open() {
        eprintln!("skipping SDL2 test: {error}");
        return;
    }
    let dir = TestDir::new("sdl2");
    let object = dir.path().join("Sdl2.o");
    run_tool(
        Command::new("clang")
            .args(["--target=arm64-apple-macos14", "-march=armv8-a", "-O1"])
            .args(["-nostdlib", "-ffreestanding", "-fno-builtin", "-c"])
            .arg(Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Sdl2.c"))
            .arg("-o")
            .arg(&object),
    );
    let libraries = [
        LIBSYSTEM,
        "/opt/lib/libSDL2-2.0.0.dylib",
        "/opt/lib/libSDL2_mixer-2.0.0.dylib",
    ]
    .map(|name| {
        let (name, file) = system_libraries::find(name).expect("our library");
        let path = dir
            .path()
            .join(Path::new(name).file_name().expect("file name"));
        fs::write(&path, file).expect("write library");
        path
    });
    let program = dir.path().join("Program");
    run_tool(
        Command::new("ld64.lld")
            .args(["-arch", "arm64", "-e", "_main"])
            .args(["-platform_version", "macos", "14.0", "14.0", "-o"])
            .arg(&program)
            .arg(&object)
            .args(&libraries),
    );

    let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .env("SDL_VIDEODRIVER", "dummy")
        .env("SDL_AUDIODRIVER", "dummy")
        .output()
        .expect("run idunn");
    assert_eq!(
        output.status.code(),
        Some(42),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
}
