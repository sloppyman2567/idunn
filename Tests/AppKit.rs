#[path = "Support/mod.rs"]
mod support;

use std::io::{BufRead, BufReader, Read};
use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

use idunn::system_libraries::{
    APPKIT, COCOA, CORE_FOUNDATION, LIBOBJC, LIBSYSTEM, METAL, QUARTZ_CORE,
};
use idunn::{host_metal, host_window};
use support::{TestDir, build_with, write_root};

/// A display that nobody sees, and the variables that lead GTK to it.
struct Display {
    server: Child,
    variables: Vec<(&'static str, String)>,
}

impl Display {
    /// Xvfb, or else the server of GTK's own broadway, which comes with GTK on
    /// some distributions.
    fn start(dir: &TestDir) -> Option<Self> {
        Self::xvfb().or_else(|| Self::broadway(dir))
    }

    fn xvfb() -> Option<Self> {
        let mut server = Command::new("Xvfb")
            .args(["-displayfd", "1", "-screen", "0", "1024x768x24"])
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .ok()?;
        // It prints the number that it chose when it is ready.
        let mut number = String::new();
        let output = server.stdout.take().expect("a pipe");
        let read = BufReader::new(output).read_line(&mut number);
        let display = Self {
            server,
            variables: vec![
                ("GDK_BACKEND", "x11".into()),
                ("DISPLAY", format!(":{}", number.trim())),
            ],
        };
        (read.is_ok() && !number.trim().is_empty()).then_some(display)
    }

    fn broadway(dir: &TestDir) -> Option<Self> {
        let folder = dir.path().to_str().expect("path").to_string();
        let server = Command::new("gtk4-broadwayd")
            .arg("--unixsocket")
            .arg(dir.path().join("web"))
            .arg(":1")
            .env("XDG_RUNTIME_DIR", &folder)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .ok()?;
        let display = Self {
            server,
            variables: vec![
                ("GDK_BACKEND", "broadway".into()),
                ("BROADWAY_DISPLAY", ":1".into()),
                ("XDG_RUNTIME_DIR", folder),
            ],
        };
        let socket = dir.path().join("broadway2.socket");
        let start = Instant::now();
        while !socket.exists() {
            if start.elapsed() > Duration::from_secs(10) {
                return None;
            }
            thread::sleep(Duration::from_millis(10));
        }
        Some(display)
    }
}

impl Drop for Display {
    fn drop(&mut self) {
        let _ = self.server.kill();
        let _ = self.server.wait();
    }
}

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
        &[COCOA, QUARTZ_CORE, METAL, LIBSYSTEM],
        &["-fobjc-arc", "-O2"],
        &link,
    ) else {
        return;
    };
    let mut child = Command::new(env!("CARGO_BIN_EXE_idunn"))
        .arg(&program)
        .arg(root.join("External/indium/test/triangle/AAPLShaders.metallib"))
        .env_remove("WAYLAND_DISPLAY")
        .envs(display.variables.iter().cloned())
        // Only software draws. The computer's own card may be busy.
        .env("VK_LOADER_DRIVERS_SELECT", "*lvp*")
        .env("INDIUM_PIPELINE_CACHE_DIR", "off")
        .env("GSK_RENDERER", "cairo")
        .env("LIBGL_ALWAYS_SOFTWARE", "1")
        .stdout(Stdio::piped())
        .spawn()
        .expect("run idunn");
    let start = Instant::now();
    let status = loop {
        if let Some(status) = child.try_wait().expect("wait for idunn") {
            break status;
        }
        if start.elapsed() > Duration::from_secs(60) {
            let _ = child.kill();
            break child.wait().expect("wait for idunn");
        }
        thread::sleep(Duration::from_millis(20));
    };
    let mut text = String::new();
    let mut output = child.stdout.take().expect("a pipe");
    output.read_to_string(&mut text).expect("read output");
    if status.code() == Some(77) {
        eprintln!("skipped: there is no software Vulkan driver (vulkan-swrast)");
        return;
    }
    assert_eq!(status.code(), Some(42), "{text}");
}
