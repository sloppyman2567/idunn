#[path = "Support/Display.rs"]
mod display;
#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::Path;
use std::process::Stdio;
use std::thread;
use std::time::{Duration, Instant};

use display::{Display, on_display, wait_for};
use idunn::system_libraries::{
    APPKIT, COCOA, CORE_FOUNDATION, CORE_GRAPHICS, LIBOBJC, LIBSYSTEM, QUARTZ_CORE,
};
use idunn::{host_drawing, host_window};
use support::{TestDir, build_with, write_root};

const INFO: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>idunn.nib</string>
<key>CFBundleIconFile</key><string>Icon</string>
<key>NSPrincipalClass</key><string>NSApplication</string><key>NSMainNibFile</key><string>Main</string></dict></plist>"#;

/// A PNG file with two red pixels above two blue ones.
const DOT: &[u8] =
    b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR\0\0\0\x02\0\0\0\x02\x08\x02\0\0\0\xfd\xd4\x9a\x73\
\0\0\0\x11IDAT\x78\xda\x63\xf8\xcf\xc0\0\x44\x0c\x60\xf2\x3f\0\x1b\xf2\x03\xfd\x8e\x08\xd4\xaf\
\0\0\0\0IEND\xae\x42\x60\x82";

/// An icns file with that picture, after a part of a kind that is not known.
fn icon() -> Vec<u8> {
    let parts: [(&[u8], &[u8]); 2] = [(b"TOC ", b"none"), (b"ic07", DOT)];
    let mut file = Vec::new();
    for (kind, content) in parts {
        file.extend([kind, &(content.len() as u32 + 8).to_be_bytes(), content].concat());
    }
    [b"icns", &(file.len() as u32 + 8).to_be_bytes()[..], &file].concat()
}

const YELLOW: u32 = 0xffff00;
const CYAN: u32 = 0x00ffff;

/// Points from the top left corner of the window's content, and their colors.
const POINTS: [(usize, usize, u32); 12] = [
    (150, 170, 0x00ff00), // the box, under a hidden view
    (150, 20, 0x333333),  // the window
    (30, 62, 0xff0000),   // the upper half of the picture
    (30, 98, 0x0000ff),
    (105, 80, 0x0000ff), // the button, beside its title
    (20, 145, 0x333333),
    (225, 55, YELLOW), // y goes down in this view
    (225, 65, 0x333333),
    (225, 95, 0x333333),
    (5, 128, 0x333333),
    (295, 142, 0x333333),
    (299, 199, 0x00ff00),
];

fn wait_until<T>(what: &str, mut find: impl FnMut() -> Option<T>) -> T {
    let start = Instant::now();
    loop {
        if let Some(found) = find() {
            return found;
        }
        assert!(start.elapsed() < Duration::from_secs(20), "no {what}");
        thread::sleep(Duration::from_millis(20));
    }
}

fn check_screen(display: &Display) {
    let look = || display.pixels().expect("the screen");
    let (left, top) = wait_until("picture", || {
        let rows = look();
        let y = rows.iter().position(|row| row.contains(&YELLOW))?;
        let x = rows[y].iter().position(|pixel| *pixel == YELLOW)?;
        Some((x - 200, y - 50))
    });
    let rows = look();
    for (x, y, color) in POINTS {
        let found = rows[top + y][left + x];
        assert_eq!(
            found, color,
            "{found:06x} instead of {color:06x} at {x}, {y}"
        );
    }
    // The icon in the titlebar.
    for color in [0xff0000, 0x0000ff] {
        let mut titlebar = rows[..top].iter().flat_map(|row| &row[left..left + 60]);
        assert!(titlebar.any(|pixel| *pixel == color), "no {color:06x} icon");
    }
    let title = rows[top + 60..top + 100]
        .iter()
        .flat_map(|row| &row[left + 105..left + 175]);
    assert!(
        title.clone().any(|pixel| pixel & 0xff0000 > 0xa00000),
        "the button has no title"
    );

    // The bar has two colors, and a layer moves over it.
    let bar = || look()[top + 135][left..left + 300].to_vec();
    let place = || bar().iter().position(|pixel| *pixel == CYAN);
    let first = wait_until("moving layer", place);
    wait_until("movement", || {
        place().filter(|now| now.abs_diff(first) > 30)
    });
    let row = wait_until("free bar", || {
        Some(bar()).filter(|row| row[10] != CYAN && row[290] != CYAN)
    });
    assert_eq!((row[2], row[298]), (0xff00ff, 0x808080));
}

#[test]
fn a_nib_file_makes_a_window_that_can_be_used() {
    if let Err(error) = host_window::open().and_then(|_| host_drawing::open()) {
        eprintln!("skipped: {error}");
        return;
    }
    let dir = TestDir::new("nib");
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
        &root.join("Fixtures/Nib.m"),
        &[COCOA, QUARTZ_CORE, CORE_GRAPHICS, LIBSYSTEM],
        &["-fobjc-arc", "-O2"],
        &link,
    ) else {
        return;
    };
    fs::write(dir.path().join("Info.plist"), INFO).expect("write Info.plist");
    fs::write(dir.path().join("Dot.png"), DOT).expect("write the picture");
    fs::write(dir.path().join("Icon.icns"), icon()).expect("write the icon");

    let writer = on_display(&display, &program)
        .arg("write")
        .stdout(Stdio::piped())
        .spawn();
    let (status, text) = wait_for(writer.expect("run idunn"));
    assert_eq!(status, Some(0), "{text}");

    let child = on_display(&display, &program)
        .stdout(Stdio::piped())
        .spawn()
        .expect("run idunn");
    // GTK's own server cannot tell what it shows.
    if display.pixels().is_some() {
        check_screen(&display);
    } else {
        eprintln!("skipped: the look at the screen, which needs Xvfb");
    }
    fs::write(dir.path().join("Seen"), "").expect("write a file");
    let (status, text) = wait_for(child);
    assert_eq!(status, Some(42), "{text}");
}
