//! Calls from the guest's Metal (`Source/Frameworks/Bragi/`) to its half on the host,
//! `Source/Frameworks/Bragi/Host/`, which turns them into Vulkan with Indium. The list is
//! `Source/Frameworks/Bragi/Bridge.def`. The host's half is only there if the build found
//! what it needs, and it opens Vulkan at the first call.

use crate::host_bridge::HostBridge;
use crate::host_library::BridgeError;

pub const SVC_IMMEDIATE: u16 = 0x50;
const LIBRARY: &str = "Metal";

#[cfg(idunn_metal)]
pub fn open() -> Result<HostBridge, BridgeError> {
    use std::ffi::c_void;

    const FUNCTIONS: &str = include_str!("Frameworks/Bragi/Bridge.def");
    unsafe extern "C" {
        /// The function with this number in the list.
        safe fn bragi_function(number: usize) -> *const c_void;
    }
    // SAFETY: Host.cpp checks its functions against the same list.
    Ok(unsafe { HostBridge::new(LIBRARY, FUNCTIONS, |number, _| bragi_function(number)) })
}

#[cfg(not(idunn_metal))]
pub fn open() -> Result<HostBridge, BridgeError> {
    Err(BridgeError::NotBuilt { library: LIBRARY })
}
