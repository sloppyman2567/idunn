//! Libraries of the host that guest libraries are built on. They are opened at
//! the first call, so other programs do not need them.

use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::fmt;

#[derive(Debug, PartialEq, Eq)]
pub enum BridgeError {
    LibraryMissing {
        library: &'static str,
        reason: String,
    },
    FunctionMissing {
        library: &'static str,
        function: &'static str,
    },
    NotBuilt {
        library: &'static str,
    },
    UnknownFunction {
        library: &'static str,
        number: u64,
    },
    BadPointer {
        function: &'static str,
        address: u64,
    },
}

impl fmt::Display for BridgeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::LibraryMissing { library, reason } => {
                write!(f, "this program needs {library} on this computer: {reason}")
            }
            Self::FunctionMissing { library, function } => write!(
                f,
                "this computer's {library} has no function {function}; install a newer one"
            ),
            Self::NotBuilt { library } => write!(
                f,
                "this program needs {library}, and this Idunn was built without it; see README.md"
            ),
            Self::UnknownFunction { library, number } => {
                write!(f, "unknown {library} function number {number}")
            }
            Self::BadPointer { function, address } => write!(
                f,
                "the program passed the bad address 0x{address:x} to {function}"
            ),
        }
    }
}

impl std::error::Error for BridgeError {}

/// A library that stays open.
pub struct HostLibrary(*mut c_void);

impl HostLibrary {
    /// `name` is for messages.
    pub fn open(name: &'static str, file: &CStr) -> Result<Self, BridgeError> {
        // SAFETY: the name is a C string. The library's start functions run.
        let library = unsafe { dlopen(file.as_ptr(), RTLD_NOW) };
        if library.is_null() {
            // SAFETY: after a failed dlopen this is a C string.
            let reason = unsafe { CStr::from_ptr(dlerror()) };
            return Err(BridgeError::LibraryMissing {
                library: name,
                reason: reason.to_string_lossy().into_owned(),
            });
        }
        Ok(Self(library))
    }

    /// The address of a function, or NULL.
    pub fn find(&self, function: &str) -> *mut c_void {
        let name = CString::new(function).expect("names have no NUL");
        // SAFETY: the library is open and the name is a C string.
        unsafe { dlsym(self.0, name.as_ptr()) }
    }
}

const RTLD_NOW: c_int = 2;

unsafe extern "C" {
    fn dlopen(name: *const c_char, flags: c_int) -> *mut c_void;
    fn dlerror() -> *const c_char;
    fn dlsym(library: *mut c_void, name: *const c_char) -> *mut c_void;
}
