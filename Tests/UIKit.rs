#[path = "Support/Display.rs"]
mod display;
#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::io::{BufRead, BufReader};
use std::path::Path;
use std::process::{Command, Stdio};

use display::{Display, on_display, wait_for};
use idunn::system_libraries::{
    CORE_FOUNDATION, CORE_GRAPHICS, FOUNDATION, LIBOBJC, LIBSYSTEM, METAL, QUARTZ_CORE, UIKIT,
};
use idunn::{host_metal, host_window};
use support::{TestDir, build_with, write_root};

const INFO: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>test.idunn.uikit</string>
<key>CFBundleExecutable</key><string>Program</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UIApplicationSupportsIndirectInputEvents</key><true/>
<key>UISupportedInterfaceOrientations</key><array>
<string>UIInterfaceOrientationLandscapeLeft</string>
<string>UIInterfaceOrientationLandscapeRight</string></array>
</dict></plist>"#;

/// Our libraries are for macOS, and the linker does not mix. So the program says
/// afterwards that it is for iOS, in its `LC_BUILD_VERSION`.
fn become_ios(program: &Path) {
    let mut bytes = fs::read(program).expect("read program");
    let word = |at: usize| u32::from_le_bytes(bytes[at..at + 4].try_into().expect("four bytes"));
    let mut at = 32;
    while word(at) != 0x32 {
        at += word(at + 4) as usize;
    }
    bytes[at + 8] = 2;
    fs::write(program, bytes).expect("write program");
}

fn xdotool(display: &Display, arguments: &[&str]) -> String {
    let output = Command::new("xdotool")
        .args(arguments)
        .envs(display.variables.iter().cloned())
        .output()
        .expect("run xdotool");
    assert!(output.status.success(), "xdotool {arguments:?}");
    String::from_utf8(output.stdout).expect("text")
}

/// Do as the program asks. There is no window manager, so windows are at the top left.
fn act(display: &Display, what: &str) {
    let click = |x: i32, y: i32| {
        let (x, y) = (x.to_string(), y.to_string());
        xdotool(display, &["mousemove", &x, &y, "click", "1"]);
    };
    // The last window with a name, as GTK has a small hidden one too.
    let size = |name: &str| {
        let windows = xdotool(
            display,
            &["search", "--sync", "--onlyvisible", "--name", name],
        );
        let window = windows.lines().last().expect("a window");
        let text = xdotool(display, &["getwindowgeometry", "--shell", window]);
        let part = |name: &str| {
            let line = text.lines().find_map(|line| line.strip_prefix(name));
            line.and_then(|number| number.parse::<i32>().ok())
                .expect("a number")
        };
        (part("WIDTH="), part("HEIGHT="))
    };
    match what {
        "click" => click(300, 300),
        "key" => drop(xdotool(display, &["key", "a"])),
        "text" => drop(xdotool(display, &["key", "h", "key", "i"])),
        // The lower one of two buttons.
        "dismiss" => {
            let (width, height) = size("^Question$");
            click(width / 2, height - 30);
        }
        // The button at the end of the title bar.
        "close" => {
            let (width, _) = size("^Program$");
            click(width - 25, 27);
        }
        _ => {}
    }
}

#[test]
fn an_ios_program_draws_and_gets_touches_keys_and_answers() {
    if let Err(error) = host_metal::open().and_then(|_| host_window::open()) {
        eprintln!("skipped: {error}");
        return;
    }
    let dir = TestDir::new("uikit");
    let Some(display) = Display::start(&dir) else {
        eprintln!("skipped: there is neither Xvfb nor gtk4-broadwayd");
        return;
    };
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let system = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC, CORE_GRAPHICS]);
    let link = ["-syslibroot", &system];
    let Some(program) = build_with(
        &dir,
        &root.join("Fixtures/UIKit.m"),
        &[
            UIKIT,
            CORE_GRAPHICS,
            QUARTZ_CORE,
            METAL,
            FOUNDATION,
            LIBSYSTEM,
        ],
        &["-fobjc-arc", "-O2"],
        &link,
    ) else {
        return;
    };
    become_ios(&program);
    fs::write(dir.path().join("Info.plist"), INFO).expect("write Info.plist");

    let is_x11 = display.variables.iter().any(|(name, _)| *name == "DISPLAY");
    let has_xdotool = Command::new("xdotool")
        .arg("version")
        .stdout(Stdio::null())
        .status()
        .is_ok_and(|status| status.success());
    let mut command = on_display(&display, &program);
    if is_x11 && has_xdotool {
        command.arg("input");
    } else {
        eprintln!("without input: that needs Xvfb and xdotool");
    }
    let mut child = command
        .env("XDG_DATA_HOME", dir.path().join("data"))
        .stdout(Stdio::piped())
        .spawn()
        .expect("run idunn");
    let mut text = String::new();
    for line in BufReader::new(child.stdout.take().expect("a pipe")).lines() {
        let line = line.expect("read output");
        act(&display, &line);
        text += &line;
    }
    let (status, _) = wait_for(child);
    if status == Some(77) {
        eprintln!("skipped: there is no software Vulkan driver (vulkan-swrast)");
        return;
    }
    assert_eq!(status, Some(42), "{text}");
}
