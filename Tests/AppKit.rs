#[path = "Support/Display.rs"]
mod display;
#[path = "Support/mod.rs"]
mod support;

use std::io::{BufRead, BufReader};
use std::path::Path;
use std::process::Stdio;
use std::thread;
use std::time::Duration;

use display::{Display, on_display, wait_for};
use idunn::system_libraries::{
    APPKIT, COCOA, CORE_FOUNDATION, CORE_GRAPHICS, LIBOBJC, LIBSYSTEM, METAL, QUARTZ_CORE, WEBKIT,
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

/// Do as the program asks. There is no window manager, so its window is at the top left.
fn act(display: &Display, what: &str) {
    let words: Vec<_> = what.split(' ').collect();
    let place = || {
        let text = display.xdotool(&["getmouselocation", "--shell"]);
        let part = |name: &str| {
            text.lines()
                .find_map(|line| line.strip_prefix(name).map(String::from))
        };
        (part("X=").expect("a place"), part("Y=").expect("a place"))
    };
    match words[..] {
        ["focus"] => {
            let search = ["search", "--sync", "--onlyvisible", "--name", "^Mouse$"];
            let windows = display.xdotool(&search);
            let window = windows.lines().last().expect("a window");
            display.xdotool(&["windowfocus", window]);
        }
        ["press", "w"] => drop(display.xdotool(&["keydown", "w"])),
        ["press", "shift"] => drop(display.xdotool(&["keydown", "shift"])),
        ["release", "both"] => drop(display.xdotool(&["keyup", "w", "keyup", "shift"])),
        ["press", "button"] => drop(display.xdotool(&["mousedown", "3"])),
        ["release", "button"] => drop(display.xdotool(&["mouseup", "3"])),
        ["move", "to", x, y] => drop(display.xdotool(&["mousemove", x, y])),
        ["move", "by", x, y, times, "times"] => {
            for _ in 0..times.parse().expect("a number") {
                display.xdotool(&["mousemove_relative", "--", x, y]);
                thread::sleep(Duration::from_millis(10));
            }
        }
        ["is", "at", x, y] => assert_eq!(place(), (x.into(), y.into())),
        _ => {}
    }
}

#[test]
fn a_program_holds_the_pointer() {
    if let Err(error) = host_window::open() {
        eprintln!("skipped: {error}");
        return;
    }
    let dir = TestDir::new("mouse");
    let Some(display) = Display::start(&dir).filter(Display::has_input) else {
        eprintln!("skipped: that needs Xvfb and xdotool");
        return;
    };
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let headers = write_root(&dir, &[APPKIT, CORE_FOUNDATION, LIBOBJC]);
    let Some(program) = build_with(
        &dir,
        &root.join("Fixtures/Mouse.m"),
        &[COCOA, CORE_GRAPHICS, LIBSYSTEM],
        &["-fobjc-arc", "-O2"],
        &["-syslibroot", &headers],
    ) else {
        return;
    };
    let mut child = on_display(&display, &program)
        .stdout(Stdio::piped())
        .spawn()
        .expect("run idunn");
    let mut text = String::new();
    for line in BufReader::new(child.stdout.take().expect("a pipe")).lines() {
        let line = line.expect("read output");
        act(&display, &line);
        text += &line;
        text += "\n";
    }
    assert_eq!(wait_for(child).0, Some(42), "{text}");
}
