#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::host_metal;
use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM, METAL};
use support::{TestDir, build_with, write_root};

#[test]
fn draws_and_computes_without_a_window() {
    if let Err(error) = host_metal::open() {
        eprintln!("skipped: {error}");
        return;
    }
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let shaders = [
        "basic-compute/add",
        "triangle/AAPLShaders",
        "texturing/shaders",
    ];
    let shaders = shaders.map(|name| {
        let file = root.join("External/indium/test").join(name);
        file.with_extension("metallib")
    });
    for optimization in ["-O2", "-O0"] {
        let dir = TestDir::new("metal");
        let link = [
            "-syslibroot",
            &write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]),
        ];
        let Some(program) = build_with(
            &dir,
            &root.join("Fixtures/Metal.m"),
            &[METAL, FOUNDATION, LIBOBJC, LIBSYSTEM],
            &["-fobjc-arc", optimization],
            &link,
        ) else {
            return;
        };
        let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .args(&shaders)
            // Only Mesa's software driver. The computer's own card may be busy.
            .env("VK_LOADER_DRIVERS_SELECT", "*lvp*")
            .env("INDIUM_PIPELINE_CACHE_DIR", "off")
            .output()
            .expect("run idunn");
        let text =
            String::from_utf8_lossy(&output.stdout) + String::from_utf8_lossy(&output.stderr);
        if output.status.code() == Some(77) {
            eprintln!("skipped: there is no software Vulkan driver (vulkan-swrast)");
            return;
        }
        assert_eq!(output.status.code(), Some(42), "{optimization}: {text}");
    }
}
