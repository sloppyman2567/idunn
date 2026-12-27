//! The libraries that Idunn brings itself.
//!
//! macOS keeps its libraries in one large cache, not as files, so programs
//! only name them. SDL2 is not part of macOS, but a program's own copy draws
//! through Cocoa and Metal, while ours uses the host's SDL2. `Tools/Build.rs`
//! compiles them from the folders in `Source/`.

pub const LIBSYSTEM: &str = "/usr/lib/libSystem.B.dylib";

macro_rules! guest_library {
    ($folder:literal) => {
        include_bytes!(concat!(env!("OUT_DIR"), "/", $folder, ".dylib"))
    };
}
static LIBSYSTEM_FILE: &[u8] = guest_library!("LibSystem");
/// Used whatever folder the program expects them in.
static ANYWHERE: [(&str, &[u8]); 2] = [
    ("libSDL2-2.0.0.dylib", guest_library!("Sdl2")),
    ("libSDL2_mixer-2.0.0.dylib", guest_library!("Sdl2Mixer")),
];

/// Our library for a library name, with the name it is loaded under. `None`
/// if it is not one of ours, or if it could not be built because a compiler
/// was missing.
pub fn find(name: &str) -> Option<(&'static str, &'static [u8])> {
    let file_name = name.rsplit('/').next().unwrap_or(name);
    let (name, file) = if name == LIBSYSTEM {
        (LIBSYSTEM, LIBSYSTEM_FILE)
    } else {
        *ANYWHERE.iter().find(|(known, _)| *known == file_name)?
    };
    (!file.is_empty()).then_some((name, file))
}
