//! Calls from the guest's Metal (`Source/Frameworks/Bragi/`) to its half on the host,
//! `Source/Frameworks/Bragi/Host/`, which turns them into Vulkan with Indium. The list is
//! `Source/Frameworks/Bragi/Bridge.def`. The host's half is only there if the build found
//! what it needs, and it opens Vulkan at the first call.

use std::ffi::c_int;
#[cfg(idunn_metal)]
use std::ffi::c_void;

use crate::host_bridge::HostBridge;
use crate::host_library::BridgeError;

pub const SVC_IMMEDIATE: u16 = 0x50;
const LIBRARY: &str = "Metal";

#[cfg(idunn_metal)]
pub fn open() -> Result<HostBridge, BridgeError> {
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

/// `struct bragi_picture` in `Source/Frameworks/Bragi/Host/Picture.h`.
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct PictureFacts {
    pub modifier: u64,
    pub fourcc: u32,
    pub width: u32,
    pub height: u32,
    pub offset: u32,
    pub row_bytes: u32,
    pub file: c_int,
}

/// A picture in memory that another library can use without a copy. The program does not
/// draw into it again until this is gone.
pub struct SharedPicture {
    pub facts: PictureFacts,
    #[cfg(idunn_metal)]
    taken: *mut c_void,
}

// SAFETY: the host's half counts the users of a picture for all threads.
unsafe impl Send for SharedPicture {}

#[cfg(idunn_metal)]
mod shared_picture {
    use super::*;

    unsafe extern "C" {
        fn bragi_picture_take(texture: u64, facts: *mut PictureFacts) -> *mut c_void;
        fn bragi_picture_give_back(taken: *mut c_void);
    }

    impl SharedPicture {
        /// `None` if the texture is not one of `bragi_shared_texture`.
        ///
        /// # Safety
        ///
        /// `texture` must be zero or a number that Metal's bridge gave.
        pub unsafe fn take(texture: u64) -> Option<Self> {
            let mut facts = PictureFacts::default();
            // SAFETY: the caller has a texture, and the facts have room.
            let taken = unsafe { bragi_picture_take(texture, &mut facts) };
            (!taken.is_null()).then_some(Self { facts, taken })
        }
    }

    impl Drop for SharedPicture {
        fn drop(&mut self) {
            // SAFETY: `take` got it, and this is the only time.
            unsafe { bragi_picture_give_back(self.taken) }
        }
    }
}

#[cfg(not(idunn_metal))]
impl SharedPicture {
    /// # Safety
    ///
    /// None: there are no textures without Metal.
    pub unsafe fn take(_texture: u64) -> Option<Self> {
        None
    }
}
