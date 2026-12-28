#[path = "Support/Display.rs"]
mod display;
#[path = "Support/mod.rs"]
mod support;

use std::path::Path;
use std::process::Stdio;

use display::{Display, on_display, wait_for};
use idunn::system_libraries::{
    APPKIT, COCOA, CORE_FOUNDATION, LIBOBJC, LIBSYSTEM, METAL, QUARTZ_CORE, WEBKIT,
};
use idunn::{host_metal, host_window};
use support::{TestDir, build_with, write_root};

#[test]
fn a_window_draws_gets_events_and_closes() {
    if let Err(error) = host_metal::open().and_then(|_| host_window::open()) {
        eprintln!("skipped: {error}");
        return;
    }
    let dir = TestDir::new("appkit");
    let Some(display) = Display::start(&dir) else {
        eprintln!("skipped: there is neither Xvfb nor gtk4-broadwayd");
        return;
    };
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let link = [
        "-syslibroot",
        &write_root(&dir, &[APPKIT, CORE_FOUNDATION, LIBOBJC]),
    ];
    let Some(program) = build_with(
        &dir,
        &root.join("Fixtures/AppKit.m"),
        &[COCOA, QUARTZ_CORE, METAL, WEBKIT, LIBSYSTEM],
        &["-fobjc-arc", "-O2"],
        &link,
    ) else {
        return;
    };
    let child = on_display(&display, &program)
        .arg(root.join("External/indium/test/triangle/AAPLShaders.metallib"))
        .stdout(Stdio::piped())
        .spawn()
        .expect("run idunn");
    let (status, text) = wait_for(child);
    if status == Some(77) {
        eprintln!("skipped: there is no software Vulkan driver (vulkan-swrast)");
        return;
    }
    assert_eq!(status, Some(42), "{text}");
}
