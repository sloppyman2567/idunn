//! The macOS system libraries that Machcompat brings itself.
//!
//! macOS keeps its libraries in one large cache, not as files, so programs
//! only name them. `Tools/Build.rs` compiles ours from `Source/LibSystem/`.

pub const LIBSYSTEM: &str = "/usr/lib/libSystem.B.dylib";
static LIBSYSTEM_FILE: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/libSystem.B.dylib"));

/// The Mach-O file for a library name. `None` if it is not one of ours, or if
/// it could not be built because a compiler was missing.
pub fn find(name: &str) -> Option<&'static [u8]> {
    let file = match name {
        LIBSYSTEM => LIBSYSTEM_FILE,
        _ => return None,
    };
    (!file.is_empty()).then_some(file)
}
