#[path = "Support/Display.rs"]
mod display;
#[path = "Support/mod.rs"]
mod support;

use std::fs::{self, File, TryLockError};
use std::io::{BufRead, BufReader};
use std::path::Path;
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

use display::{Display, on_display, wait_for};
use idunn::system_libraries::{
    CORE_FOUNDATION, CORE_GRAPHICS, FOUNDATION, LIBOBJC, LIBSYSTEM, METAL, QUARTZ_CORE, UIKIT,
};
use idunn::{host_metal, host_window};
use support::{TestDir, become_ios, build_with, write_root};

const INFO: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>test.idunn.uikit</string>
<key>CFBundleExecutable</key><string>Program</string>
<key>CFBundleIcons</key><dict><key>CFBundlePrimaryIcon</key><dict>
<key>CFBundleIconFiles</key><array><string>AppIcon60x60</string></array></dict></dict>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UIApplicationSupportsIndirectInputEvents</key><true/>
<key>UISupportedInterfaceOrientations</key><array>
<string>UIInterfaceOrientationLandscapeLeft</string>
<string>UIInterfaceOrientationLandscapeRight</string></array>
</dict></plist>"#;

const ORANGE: u32 = 0xff8000;

/// An orange PNG file as Xcode writes it for iOS, with a row for each filter.
fn icon() -> Vec<u8> {
    const SIDE: usize = 5;
    let pixel = [0x00, 0x80, 0xff, 0xff];
    let first = |filter: u8, first: [u8; 4]| {
        let mut row = vec![filter];
        row.extend(first);
        row.resize(1 + 4 * SIDE, 0);
        row
    };
    let mut rows = vec![0];
    rows.extend(pixel.repeat(SIDE));
    rows.extend(first(1, pixel));
    rows.extend(first(2, [0; 4]));
    rows.extend(first(3, pixel.map(|part| part - part / 2)));
    rows.extend(first(4, [0; 4]));
    let size = rows.len() as u16;
    let data = [&[1][..], &size.to_le_bytes(), &(!size).to_le_bytes(), &rows].concat();
    let header = [
        &[0, 0, 0, SIDE as u8][..],
        &[0, 0, 0, SIDE as u8],
        &[8, 6, 0, 0, 0],
    ]
    .concat();
    let mut file = b"\x89PNG\r\n\x1a\n".to_vec();
    let chunks: [(&[u8], &[u8]); 4] = [
        (b"CgBI", &[0x50, 0, 0x20, 2]),
        (b"IHDR", &header),
        (b"IDAT", &data),
        (b"IEND", &[]),
    ];
    for (kind, content) in chunks {
        file.extend((content.len() as u32).to_be_bytes());
        file.extend([kind, content, &[0; 4]].concat());
    }
    file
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
        "space" => drop(xdotool(display, &["key", "space"])),
        "arrows" => {
            let keys = "Right Right Right Right Left Up Down space".split(' ');
            let press = ["key", "--delay", "10"].into_iter().chain(keys);
            xdotool(display, &press.collect::<Vec<_>>());
        }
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

/// The program draws a red rectangle on green, and all of it gets to the screen.
fn check_picture(display: &Display) {
    const RED: u32 = 0xff0000;
    let start = Instant::now();
    let rows = loop {
        let rows = display.pixels().expect("the screen");
        if rows.concat().contains(&RED) {
            break rows;
        }
        assert!(start.elapsed() < Duration::from_secs(10), "no picture");
        thread::sleep(Duration::from_millis(20));
    };
    let top = rows.iter().position(|row| row.contains(&RED)).expect("red");
    let left = rows[top].iter().position(|pixel| *pixel == RED);
    let left = left.expect("red");
    let mut titlebar = rows[..top].iter().flatten();
    assert!(titlebar.any(|pixel| *pixel == ORANGE), "no icon");
    for (y, row) in rows[top - 1..=top + 23].iter().enumerate() {
        for (x, pixel) in row[left - 1..=left + 61].iter().enumerate() {
            let is_red = (1..=23).contains(&y) && (1..=61).contains(&x);
            let is_right = match is_red {
                true => *pixel == RED,
                false => matches!(pixel, 0x007f00 | 0x008000),
            };
            assert!(is_right, "{pixel:06x} at {x}, {y} of the picture");
        }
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
    fs::write(dir.path().join("AppIcon60x60@2x.png"), icon()).expect("write the icon");

    let is_x11 = display.variables.iter().any(|(name, _)| *name == "DISPLAY");
    let has_xdotool = Command::new("xdotool")
        .arg("version")
        .stdout(Stdio::null())
        .status()
        .is_ok_and(|status| status.success());
    let has_input = is_x11 && has_xdotool;
    if let Err(error) = File::open("/dev/udmabuf") {
        eprintln!("without shared pictures: /dev/udmabuf: {error}");
    }
    if !has_input {
        eprintln!("without input: that needs Xvfb and xdotool");
    }
    let home = dir.path().join("data/idunn/test.idunn.uikit");
    let run = |option: Option<&str>, mode: &str| {
        let copies = if mode == "touch-keys" { "dmabuf" } else { "" };
        let mut command = match option {
            Some(option) => on_display(&display, Path::new(option)),
            None => on_display(&display, &program),
        };
        if option.is_some() {
            command.arg(&program);
        }
        if has_input {
            command.arg(mode);
        }
        let mut child = command
            .env("XDG_DATA_HOME", dir.path().join("data"))
            // Pictures get to the window in shared memory and as copies.
            .env("GDK_DISABLE", copies)
            .stdout(Stdio::piped())
            .spawn()
            .expect("run idunn");
        let mut text = String::new();
        for line in BufReader::new(child.stdout.take().expect("a pipe")).lines() {
            let line = line.expect("read output");
            if text.is_empty() && has_input {
                check_picture(&display);
            }
            act(&display, &line);
            if line == "background" {
                // The next start of the program waits for this one.
                let lock = File::open(&home).expect("its folder").try_lock();
                assert!(matches!(lock, Err(TryLockError::WouldBlock)), "{lock:?}");
            }
            text += &line;
            text += "\n";
        }
        (wait_for(child).0, text)
    };
    let (status, text) = run(None, "input");
    if status == Some(77) {
        eprintln!("skipped: there is no software Vulkan driver (vulkan-swrast)");
        return;
    }
    if !has_input {
        assert_eq!(status, Some(42), "{text}");
        return;
    }
    // Closing the window ends it, after its background tasks. Only a program without
    // background hears of its end.
    assert_eq!(status, Some(0), "{text}");
    assert!(text.ends_with("close\nbackground\nsaved\n"), "{text}");
    let exits = "<key>UIApplicationExitsOnSuspend</key><true/>\n</dict></plist>";
    let info = INFO.replace("</dict></plist>", exits);
    fs::write(dir.path().join("Info.plist"), info).expect("write Info.plist");
    // As if it still saved.
    let lock = File::open(&home).expect("its folder");
    lock.lock().expect("lock the folder");
    let start = Instant::now();
    let unlock = thread::spawn(move || {
        thread::sleep(Duration::from_secs(3));
        drop(lock);
    });
    let (status, text) = run(None, "input");
    unlock.join().expect("unlock the folder");
    assert!(start.elapsed() > Duration::from_secs(3), "{text}");
    assert_eq!(status, Some(0), "{text}");
    assert!(text.ends_with("close\nterminate\n"), "{text}");

    // The user can turn on keys as touches, and so can the program with a file.
    let (status, text) = run(Some("--touch-keys"), "touch-keys");
    assert_eq!(status, Some(42), "{text}");
    let file = dir.path().join("com.apple.uikit.inputalternatives.plist");
    let content = "<plist version=\"1.0\"><dict><key>defaultEnablement</key><true/></dict></plist>";
    fs::write(file, content).expect("write the file");
    let (status, text) = run(None, "touch-keys");
    assert_eq!(status, Some(42), "{text}");
}
