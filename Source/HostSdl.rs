//! Calls from the guest's SDL2 (`Source/Sdl2/`) to the host's.
//!
//! The guest traps with `svc #0x4d`, a function number from
//! `Source/Sdl2/Bridge.def` in x16 and up to six arguments in x0 to x5. Only
//! integers and pointers are passed, never floating-point numbers. The host's
//! library is opened at the first call, so other programs do not need it.

use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::fmt;

use crate::machine::Guest;

pub const SVC_IMMEDIATE: u16 = 0x4d;
const LIBRARY: &CStr = c"libSDL2-2.0.so.0";
const FUNCTIONS: &str = include_str!("Sdl2/Bridge.def");
const MAX_ARGUMENTS: usize = 6;
// Where the guest wants a text result, and how much room there is.
const TEXT_REGISTER: u32 = 6;
const TEXT_SIZE_REGISTER: u32 = 7;
/// No call needs more, and a wrong size must not take all memory.
const MAX_BUFFER_SIZE: u64 = 1 << 28;
const MAX_TEXT_SIZE: usize = 1 << 20;

#[derive(Debug, PartialEq, Eq)]
pub enum BridgeError {
    LibraryMissing {
        reason: String,
    },
    FunctionMissing {
        function: &'static str,
    },
    UnknownFunction {
        number: u64,
    },
    BadPointer {
        function: &'static str,
        address: u64,
    },
}

impl fmt::Display for BridgeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let library = LIBRARY.to_string_lossy();
        match self {
            Self::LibraryMissing { reason } => {
                write!(f, "this program needs SDL2 on this computer: {reason}")
            }
            Self::FunctionMissing { function } => {
                write!(
                    f,
                    "{library} has no function {function}; install a newer SDL2"
                )
            }
            Self::UnknownFunction { number } => write!(f, "unknown SDL2 function number {number}"),
            Self::BadPointer { function, address } => {
                write!(
                    f,
                    "the program passed the bad address 0x{address:x} to {function}"
                )
            }
        }
    }
}

impl std::error::Error for BridgeError {}

/// A number of bytes, multiplied by the value of an argument if there is one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Size {
    unit: u64,
    times: Option<usize>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Argument {
    Value,
    Text,
    Input(Size),
    Output(Size),
}

#[derive(Debug)]
struct Function {
    name: &'static str,
    arguments: Vec<Argument>,
    returns_text: bool,
}

/// Both halves of the result, for the functions that return 16 bytes.
#[repr(C)]
struct Pair {
    first: u64,
    second: u64,
}

type HostFunction = unsafe extern "C" fn(u64, u64, u64, u64, u64, u64) -> Pair;

pub struct HostSdl {
    functions: Vec<(Function, Option<HostFunction>)>,
}

impl HostSdl {
    pub fn open() -> Result<Self, BridgeError> {
        // SAFETY: the name is a C string. SDL2's own start functions run.
        let library = unsafe { dlopen(LIBRARY.as_ptr(), RTLD_NOW) };
        if library.is_null() {
            // SAFETY: after a failed dlopen this is a C string.
            let reason = unsafe { CStr::from_ptr(dlerror()) };
            return Err(BridgeError::LibraryMissing {
                reason: reason.to_string_lossy().into_owned(),
            });
        }
        let functions = functions()
            .map(|function| {
                let name = CString::new(function.name).expect("names have no NUL");
                // SAFETY: the library stays open. Every function in the list
                // takes at most six integers or pointers, and the System V
                // ABI lets a caller pass more registers than are used and
                // read rdx after a function that returns one value.
                let address = unsafe {
                    std::mem::transmute::<*mut c_void, Option<HostFunction>>(dlsym(
                        library,
                        name.as_ptr(),
                    ))
                };
                (function, address)
            })
            .collect();
        Ok(Self { functions })
    }

    /// Call function `number` with the arguments in the guest's registers.
    /// Returns the new x0 and x1.
    pub fn call(&self, cpu: &Guest, number: u64) -> Result<(u64, u64), BridgeError> {
        let (function, address) = usize::try_from(number)
            .ok()
            .and_then(|index| self.functions.get(index))
            .ok_or(BridgeError::UnknownFunction { number })?;
        let address = address.ok_or(BridgeError::FunctionMissing {
            function: function.name,
        })?;
        let bad_pointer = |address| BridgeError::BadPointer {
            function: function.name,
            address,
        };

        let mut values = [0u64; MAX_ARGUMENTS];
        // Copies of what the guest's pointers lead to. Whole words, because
        // the host reads structures from them.
        let mut buffers: Vec<Vec<u64>> = Vec::new();
        let mut outputs = Vec::new();
        for (index, argument) in function.arguments.iter().enumerate() {
            let value = cpu.x(index as u32);
            values[index] = value;
            let size = match argument {
                Argument::Value => continue,
                _ if value == 0 => continue,
                Argument::Text => text_size(cpu, value).ok_or(bad_pointer(value))?,
                Argument::Input(size) | Argument::Output(size) => {
                    let times = size.times.map_or(1, |index| cpu.x(index as u32));
                    size.unit
                        .checked_mul(times)
                        .filter(|size| *size <= MAX_BUFFER_SIZE)
                        .ok_or(bad_pointer(value))? as usize
                }
            };
            let mut buffer = vec![0u64; size.div_ceil(8).max(1)];
            if !cpu.read(value, &mut bytes_of(&mut buffer)[..size]) {
                return Err(bad_pointer(value));
            }
            values[index] = buffer.as_mut_ptr() as u64;
            if matches!(argument, Argument::Output(_)) {
                outputs.push((value, buffers.len(), size));
            }
            buffers.push(buffer);
        }

        let [a, b, c, d, e, f] = values;
        // SAFETY: the arguments match the function's entry in Bridge.def:
        // buffers have the size it names, and pointers of the kind `value`
        // came from SDL2 before. As on macOS, a program that passes a
        // destroyed window or texture can crash the process.
        let result = unsafe { address(a, b, c, d, e, f) };

        for (guest, index, size) in outputs {
            if !cpu.write(guest, &bytes_of(&mut buffers[index])[..size]) {
                return Err(bad_pointer(guest));
            }
        }
        if !function.returns_text {
            return Ok((result.first, result.second));
        }
        if result.first == 0 {
            return Ok((0, 0));
        }
        // SAFETY: SDL2 returned a C string.
        let text = unsafe { CStr::from_ptr(result.first as *const c_char) }.to_bytes();
        let (guest, room) = (cpu.x(TEXT_REGISTER), cpu.x(TEXT_SIZE_REGISTER));
        let mut copy = text[..text.len().min((room as usize).saturating_sub(1))].to_vec();
        copy.push(0);
        if !cpu.write(guest, &copy) {
            return Err(bad_pointer(guest));
        }
        Ok((guest, 0))
    }
}

/// The size of a guest string with its NUL.
fn text_size(cpu: &Guest, address: u64) -> Option<usize> {
    (0..MAX_TEXT_SIZE).find_map(|index| {
        let mut byte = [0];
        if !cpu.read(address.checked_add(index as u64)?, &mut byte) {
            return Some(None);
        }
        (byte[0] == 0).then_some(Some(index + 1))
    })?
}

fn bytes_of(words: &mut [u64]) -> &mut [u8] {
    // SAFETY: any initialized word is eight valid bytes.
    unsafe { std::slice::from_raw_parts_mut(words.as_mut_ptr().cast(), words.len() * 8) }
}

/// The entries of `Bridge.def` in order, which gives them their numbers.
fn functions() -> impl Iterator<Item = Function> {
    FUNCTIONS.lines().filter_map(|line| {
        let entry = line.strip_prefix("BRIDGED(")?.strip_suffix("\")")?;
        let (name, signature) = entry.split_once(", \"").expect("a name and a signature");
        let (arguments, result) = signature.split_once("->").unwrap_or((signature, ""));
        Some(Function {
            name,
            arguments: arguments.split_whitespace().map(parse_argument).collect(),
            returns_text: result.trim() == "text",
        })
    })
}

fn parse_argument(text: &str) -> Argument {
    let size = |text: &str| {
        let (unit, times) = match text.split_once('*') {
            Some((unit, times)) => (unit, Some(times.parse().expect("an argument number"))),
            None => (text, None),
        };
        Size {
            unit: unit.parse().expect("a number of bytes"),
            times,
        }
    };
    match text.split_once(':') {
        None if text == "value" => Argument::Value,
        None if text == "text" => Argument::Text,
        Some(("input", rest)) => Argument::Input(size(rest)),
        Some(("output", rest)) => Argument::Output(size(rest)),
        _ => panic!("unknown argument kind {text} in Bridge.def"),
    }
}

const RTLD_NOW: c_int = 2;

unsafe extern "C" {
    fn dlopen(name: *const c_char, flags: c_int) -> *mut c_void;
    fn dlerror() -> *const c_char;
    fn dlsym(library: *mut c_void, name: *const c_char) -> *mut c_void;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_entry_is_understood() {
        let functions: Vec<Function> = functions().collect();
        let entries = FUNCTIONS.matches("\nBRIDGED(").count();
        assert_eq!(functions.len(), entries);
        for function in &functions {
            assert!(function.arguments.len() <= MAX_ARGUMENTS, "{function:?}");
        }
        let peep = functions
            .iter()
            .find(|function| function.name == "SDL_PeepEvents")
            .expect("SDL_PeepEvents is in the list");
        assert_eq!(
            peep.arguments[0],
            Argument::Output(Size {
                unit: 56,
                times: Some(1)
            })
        );
    }

    #[test]
    fn the_host_has_every_function() {
        let sdl = match HostSdl::open() {
            Ok(sdl) => sdl,
            Err(error) => {
                eprintln!("skipped: {error}");
                return;
            }
        };
        for (function, address) in &sdl.functions {
            assert!(address.is_some(), "{} is missing", function.name);
        }
    }
}
