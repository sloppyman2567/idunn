#[path = "Support/mod.rs"]
mod support;

use std::fs;
use std::path::Path;
use std::process::Command;

use idunn::host_sdl;
use idunn::system_libraries::{
    AUDIO_TOOLBOX, AVF_AUDIO, CORE_FOUNDATION, FOUNDATION, LIBOBJC, LIBSYSTEM,
};
use support::{TestDir, build_with, write_root};

const FRAMES: i16 = 12000;

/// Nothing is heard: SDL2 writes the sound into a file, or drops it.
#[test]
fn queues_and_units_play_every_sample_once() {
    if let Err(error) = host_sdl::open() {
        eprintln!("skipped: {error}");
        return;
    }
    let dir = TestDir::new("audio");
    let root = write_root(&dir, &[CORE_FOUNDATION, LIBOBJC]);
    let Some(program) = build_with(
        &dir,
        &Path::new(env!("CARGO_MANIFEST_DIR")).join("Fixtures/Audio.m"),
        &[AUDIO_TOOLBOX, AVF_AUDIO, FOUNDATION, LIBSYSTEM],
        &["-fobjc-arc", "-O2", "-Wno-four-char-constants"],
        &["-syslibroot", &root],
    ) else {
        return;
    };
    let run = |part: &str, driver: &str| {
        let file = dir.path().join(part);
        let output = Command::new(env!("CARGO_BIN_EXE_idunn"))
            .args([program.as_os_str(), part.as_ref()])
            .env("SDL_AUDIODRIVER", driver)
            // The names of SDL2, and of the SDL3 below sdl2-compat.
            .env("SDL_DISKAUDIOFILE", &file)
            .env("SDL_AUDIO_DISK_OUTPUT_FILE", &file)
            .output()
            .expect("run idunn");
        assert_eq!(
            output.status.code(),
            Some(42),
            "{part}: {}{}",
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
        fs::read(file).unwrap_or_default()
    };
    for part in ["run-loop", "thread", "unit", "float-unit"] {
        let bytes = run(part, "disk");
        let size = if part == "float-unit" { 4 } else { 2 };
        let sample = |bytes: &[u8]| match *bytes {
            [a, b] => i16::from_le_bytes([a, b]),
            [a, b, c, d] => (f32::from_le_bytes([a, b, c, d]) * 32768.0) as i16,
            _ => unreachable!(),
        };
        let heard: Vec<[i16; 2]> = bytes
            .chunks_exact(2 * size)
            .map(|frame| [sample(&frame[..size]), sample(&frame[size..])])
            .filter(|frame| *frame != [0, 0])
            .collect();
        let wanted: Vec<[i16; 2]> = (1..=FRAMES).map(|number| [number, -number]).collect();
        assert!(heard == wanted, "{part}: {} frames", heard.len());
    }
    run("others", "dummy");
}
