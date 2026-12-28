//! Calls from the guest's SDL2 (`Source/Libraries/Sdl2/`) to the host's, which
//! `Source/Libraries/Sdl2/Bridge.def` lists. The host's library is opened at the first
//! call, so other programs do not need it.

use std::ffi::CStr;

use crate::host_bridge::HostBridge;
use crate::host_library::{BridgeError, HostLibrary};

pub const SVC_IMMEDIATE: u16 = 0x4d;
const LIBRARY: &str = "SDL2";
const LIBRARY_FILE: &CStr = c"libSDL2-2.0.so.0";
const FUNCTIONS: &str = include_str!("Libraries/Sdl2/Bridge.def");

pub fn open() -> Result<HostBridge, BridgeError> {
    let library = HostLibrary::open(LIBRARY, LIBRARY_FILE)?;
    // SAFETY: the list has SDL2's own declarations, and the library stays open.
    Ok(unsafe { HostBridge::new(LIBRARY, FUNCTIONS, |_, name| library.find(name)) })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_host_has_every_function() {
        match open() {
            Ok(sdl) => assert_eq!(sdl.missing().collect::<Vec<_>>(), [""; 0]),
            Err(error) => eprintln!("skipped: {error}"),
        }
    }
}
