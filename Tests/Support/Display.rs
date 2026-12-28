//! An off-screen display for the tests that open windows.

use std::ffi::{CString, c_char, c_int, c_uint, c_void};
use std::fs;
use std::io::{BufRead, BufReader, Read};
use std::mem::transmute;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

use idunn::host_library::HostLibrary;

use super::support::TestDir;

/// A display that nobody sees, and the variables that lead GTK to it.
pub struct Display {
    server: Child,
    pub variables: Vec<(&'static str, String)>,
    /// What Xvfb shows, as a file of `xwd`.
    screen: Option<PathBuf>,
}

impl Display {
    /// Xvfb, or else the server of GTK's own broadway, which comes with GTK on
    /// some distributions.
    pub fn start(dir: &TestDir) -> Option<Self> {
        Self::xvfb(dir).or_else(|| Self::broadway(dir))
    }

    fn xvfb(dir: &TestDir) -> Option<Self> {
        let mut server = Command::new("Xvfb")
            // Without it, the keyboard layout goes with the program that set it.
            .arg("-noreset")
            .args(["-displayfd", "1", "-screen", "0", "1024x768x24", "-fbdir"])
            .arg(dir.path())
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
            screen: Some(dir.path().join("Xvfb_screen0")),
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
            screen: None,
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

    /// Whether tests can use its mouse and keyboard.
    #[allow(dead_code)] // not every suite does
    pub fn has_input(&self) -> bool {
        let is_x11 = self.variables.iter().any(|(name, _)| *name == "DISPLAY");
        let version = Command::new("xdotool")
            .arg("version")
            .stdout(Stdio::null())
            .status();
        is_x11 && version.is_ok_and(|status| status.success())
    }

    /// What a program for X11 prints on this display. `None` if it is not there, or fails.
    #[allow(dead_code)]
    pub fn run(&self, program: &str, arguments: &[&str]) -> Option<String> {
        let output = Command::new(program)
            .args(arguments)
            .envs(self.variables.iter().cloned())
            .output()
            .ok()?;
        let text = String::from_utf8(output.stdout).expect("text");
        output.status.success().then_some(text)
    }

    #[allow(dead_code)]
    pub fn xdotool(&self, arguments: &[&str]) -> String {
        let text = self.run("xdotool", arguments);
        text.unwrap_or_else(|| panic!("xdotool {arguments:?}"))
    }

    /// Take one of the display's keyboard layouts, as a desktop does. After a key of xdotool the
    /// old one would be back.
    #[allow(dead_code)]
    pub fn take_layout(&self, number: c_uint) {
        let x11 = HostLibrary::open("X11", c"libX11.so.6").expect("xdotool has it");
        let (_, name) = &self.variables[1];
        let name = CString::new(name.as_str()).expect("a name");
        const CORE_KEYBOARD: c_uint = 0x100; // XkbUseCoreKbd
        // SAFETY: these are their declarations in Xlib.h and XKBlib.h.
        unsafe {
            let open: unsafe extern "C" fn(*const c_char) -> *mut c_void =
                transmute(x11.find("XOpenDisplay"));
            let lock: unsafe extern "C" fn(*mut c_void, c_uint, c_uint) -> c_int =
                transmute(x11.find("XkbLockGroup"));
            let close: unsafe extern "C" fn(*mut c_void) -> c_int =
                transmute(x11.find("XCloseDisplay"));
            let display = open(name.as_ptr());
            assert!(!display.is_null(), "open the display");
            lock(display, CORE_KEYBOARD, number);
            close(display); // this also sends it
        }
    }

    /// The pixels in rows, as 0xRRGGBB. Only Xvfb can tell.
    #[allow(dead_code)] // not every suite looks
    pub fn pixels(&self) -> Option<Vec<Vec<u32>>> {
        let file = fs::read(self.screen.as_ref()?).ok()?;
        // XWDFile.h: big-endian numbers, and then the colors with 12 bytes each.
        let number = |index: usize| {
            let bytes = file[index * 4..][..4].try_into().expect("four bytes");
            u32::from_be_bytes(bytes) as usize
        };
        let (width, height, row_size) = (number(4), number(5), number(12));
        assert_eq!((number(7), number(11)), (0, 32), "BGRX pixels");
        let start = number(0) + number(19) * 12;
        let pixel = |bytes: &[u8]| u32::from_le_bytes(bytes.try_into().expect("a pixel"));
        let row = |y: usize| {
            let bytes = &file[start + y * row_size..][..width * 4];
            bytes.chunks(4).map(|one| pixel(one) & 0xff_ffff).collect()
        };
        Some((0..height).map(row).collect())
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
