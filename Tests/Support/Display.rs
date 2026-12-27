//! An off-screen display for the tests that open windows.

use std::io::{BufRead, BufReader, Read};
use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

use super::support::TestDir;

/// A display that nobody sees, and the variables that lead GTK to it.
pub struct Display {
    server: Child,
    pub variables: Vec<(&'static str, String)>,
}

impl Display {
    /// Xvfb, or else the server of GTK's own broadway, which comes with GTK on
    /// some distributions.
    pub fn start(dir: &TestDir) -> Option<Self> {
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

/// `idunn` with a program on this display. Only software draws, as the computer's own
/// card may be busy.
pub fn on_display(display: &Display, program: &Path) -> Command {
    let mut command = Command::new(env!("CARGO_BIN_EXE_idunn"));
    command
        .arg(program)
        .env_remove("WAYLAND_DISPLAY")
        .envs(display.variables.iter().cloned())
        .env("VK_LOADER_DRIVERS_SELECT", "*lvp*")
        .env("INDIUM_PIPELINE_CACHE_DIR", "off")
        .env("GSK_RENDERER", "cairo")
        // So that buttons are always at the same places.
        .env("GTK_THEME", "Adwaita")
        .env("LIBGL_ALWAYS_SOFTWARE", "1");
    command
}

/// The status and output of a program that ends within a minute.
pub fn wait_for(mut child: Child) -> (Option<i32>, String) {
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
    if let Some(mut output) = child.stdout.take() {
        output.read_to_string(&mut text).expect("read output");
    }
    (status.code(), text)
}

impl Drop for Display {
    fn drop(&mut self) {
        let _ = self.server.kill();
        let _ = self.server.wait();
    }
}
