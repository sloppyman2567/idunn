#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Command;

use idunn::host_metal;
use idunn::system_libraries::{CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM, METAL};
use support::{TestDir, become_ios, build_with, write_root};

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
    // A program for iOS gets a device like an iPhone's.
    for (optimization, is_ios) in [("-O2", false), ("-O0", false), ("-O2", true)] {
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
        if is_ios {
            become_ios(&program);
        }
        let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .arg(&program)
            .args(&shaders)
            .arg(root.join("Fixtures/Source.metal"))
            .env("XDG_DATA_HOME", dir.path())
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
        assert_eq!(
            output.status.code(),
            Some(42),
            "{optimization} {is_ios}: {text}"
        );
    }
}
