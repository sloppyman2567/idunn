//! Calls from a guest library to functions of the host, by a list.
//!
//! The guest traps with a function's number in the list in x16 and up to six
//! arguments in x0 to x5. Only integers and pointers are passed, never
//! floating-point numbers. Both sides read the same list: the guest's code for
//! the numbers, and this file for the arguments. An entry is
//! `BRIDGED(name, "arguments")`, with these kinds of arguments:
//!
//! - `value`: a number, or a pointer that only the host looks behind
//! - `text`: a C string or NULL
//! - `input:N`: a pointer to N bytes that the host reads, or NULL
//! - `output:N`: a pointer to N bytes that the host changes, or NULL
//! - `source:N` and `target:N`: the same without a copy, for much data
//! - `N*I`: N times the value of argument I, counted from 0
//! - `-> text`: the result is a C string, which is copied to the guest
//! - `-> ready`: the result is a descriptor or -1, and the call ends when it can
//!   be read. After a signal the guest makes the call again. With `-> ready:N`
//!   it ends after N milliseconds in any case, and gives 0 then and 1 otherwise.
//! - `-> descriptor`: the result is a descriptor or -1, and the guest gets a
//!   number of its own for it

use std::ffi::{CStr, c_char, c_int, c_void};
use std::os::fd::RawFd;
use std::time::Duration;

use crate::host_library::BridgeError;
use crate::machine::{Guest, POLLIN, PollFd, Polled};

const MAX_ARGUMENTS: usize = 6;
// Where the guest wants a text result, and how much room there is.
const TEXT_REGISTER: u32 = 6;
const TEXT_SIZE_REGISTER: u32 = 7;
/// No copy needs more, and a wrong size must not take all memory.
const MAX_BUFFER_SIZE: u64 = 1 << 28;
const MAX_TEXT_SIZE: usize = 1 << 20;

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
    Source(Size),
    Target(Size),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Answer {
    Value,
    Text,
    /// With the longest time to wait.
    Ready(Option<Duration>),
    Descriptor,
}

#[derive(Debug)]
struct Function {
    name: &'static str,
    arguments: Vec<Argument>,
    answer: Answer,
}

/// Both halves of the result, for the functions that return 16 bytes.
#[repr(C)]
struct Pair {
    first: u64,
    second: u64,
}

type HostFunction = unsafe extern "C" fn(u64, u64, u64, u64, u64, u64) -> Pair;

/// The host's functions for one guest library.
pub struct HostBridge {
    library: &'static str,
    functions: Vec<(Function, Option<HostFunction>)>,
}

impl HostBridge {
    /// `find` gives the address of a function by its number and name, or NULL.
    ///
    /// # Safety
    ///
    /// The functions must match their entries in the list and stay loaded.
    pub unsafe fn new(
        library: &'static str,
        list: &'static str,
        find: impl Fn(usize, &str) -> *const c_void,
    ) -> Self {
        let functions = functions(list)
            .enumerate()
            .map(|(number, function)| {
                // SAFETY: every function takes at most six integers or
                // pointers, and the System V ABI lets a caller pass more
                // registers than are used and read rdx after a function that
                // returns one value.
                let address = unsafe {
                    std::mem::transmute::<*const c_void, Option<HostFunction>>(find(
                        number,
                        function.name,
                    ))
                };
                (function, address)
            })
            .collect();
        Self { library, functions }
    }

    /// The functions that this host does not have.
    pub fn missing(&self) -> impl Iterator<Item = &'static str> {
        let missing = self
            .functions
            .iter()
            .filter(|(_, address)| address.is_none());
        missing.map(|(function, _)| function.name)
    }

    /// Call function `number` with the arguments in the guest's registers.
    /// Returns the new x0 and x1, or `None` if a signal came first and the
    /// guest has to make the call again. `share` gives the guest a number for a
    /// descriptor.
    pub fn call(
        &self,
        cpu: &Guest,
        number: u64,
        share: impl FnOnce(RawFd) -> Option<u64>,
    ) -> Result<Option<(u64, u64)>, BridgeError> {
        let (function, address) = usize::try_from(number)
            .ok()
            .and_then(|index| self.functions.get(index))
            .ok_or(BridgeError::UnknownFunction {
                library: self.library,
                number,
            })?;
        let address = address.ok_or(BridgeError::FunctionMissing {
            library: self.library,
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
        // Memory that the host uses without a copy.
        let mut direct = Vec::new();
        for (index, argument) in function.arguments.iter().enumerate() {
            let value = cpu.x(index as u32);
            values[index] = value;
            let bytes = |size: &Size| {
                let times = size.times.map_or(1, |index| cpu.x(index as u32));
                size.unit.checked_mul(times).ok_or(bad_pointer(value))
            };
            let size = match argument {
                Argument::Value => continue,
                _ if value == 0 => continue,
                Argument::Text => text_size(cpu, value).ok_or(bad_pointer(value))?,
                Argument::Input(size) | Argument::Output(size) => bytes(size).and_then(|size| {
                    let size = (size <= MAX_BUFFER_SIZE).then_some(size as usize);
                    size.ok_or(bad_pointer(value))
                })?,
                Argument::Source(size) | Argument::Target(size) => {
                    direct.push((index, bytes(size)? as usize, argument));
                    continue;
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

        // After the copies, which hold the memory themselves.
        let held = (!direct.is_empty()).then(|| cpu.hold_memory());
        for (index, size, argument) in direct {
            if size == 0 {
                values[index] = 0;
                continue;
            }
            let writable = matches!(argument, Argument::Target(_));
            let host = cpu.host_address(values[index], size, writable);
            values[index] = host.ok_or(bad_pointer(values[index]))?.as_ptr() as u64;
        }

        let [a, b, c, d, e, f] = values;
        // SAFETY: the arguments match the function's entry in the list:
        // buffers have the size it names, and pointers of the kind `value`
        // came from the host before. As on macOS, a program that passes a
        // destroyed window or texture can crash the process.
        let result = unsafe { address(a, b, c, d, e, f) };
        drop(held);

        for (guest, index, size) in outputs {
            if !cpu.write(guest, &bytes_of(&mut buffers[index])[..size]) {
                return Err(bad_pointer(guest));
            }
        }
        match function.answer {
            Answer::Value => return Ok(Some((result.first, result.second))),
            Answer::Ready(limit) => {
                let fd = result.first as c_int;
                if fd < 0 {
                    return Ok(Some((1, 0)));
                }
                let mut fds = [PollFd::new(fd, POLLIN)];
                return Ok(match cpu.poll(&mut fds, limit) {
                    Ok(Polled::Ended | Polled::Interrupted) => None,
                    Ok(Polled::Done) => Some(((fds[0].revents != 0).into(), 0)),
                    // It shows in the call that follows.
                    Err(_) => Some((1, 0)),
                });
            }
            Answer::Descriptor => {
                let fd = result.first as c_int;
                let shared = (fd >= 0).then(|| share(fd)).flatten();
                return Ok(Some((shared.unwrap_or(u64::MAX), 0)));
            }
            Answer::Text if result.first == 0 => return Ok(Some((0, 0))),
            Answer::Text => {}
        }
        // SAFETY: the function returned a C string.
        let text = unsafe { CStr::from_ptr(result.first as *const c_char) }.to_bytes();
        let (guest, room) = (cpu.x(TEXT_REGISTER), cpu.x(TEXT_SIZE_REGISTER));
        let mut copy = text[..text.len().min((room as usize).saturating_sub(1))].to_vec();
        copy.push(0);
        if !cpu.write(guest, &copy) {
            return Err(bad_pointer(guest));
        }
        Ok(Some((guest, 0)))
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

/// The entries of a list in order, which gives them their numbers.
fn functions(list: &'static str) -> impl Iterator<Item = Function> {
    list.lines().filter_map(|line| {
        let entry = line.strip_prefix("BRIDGED(")?.strip_suffix("\")")?;
        let (name, signature) = entry.split_once(", \"").expect("a name and a signature");
        let (arguments, result) = signature.split_once("->").unwrap_or((signature, ""));
        Some(Function {
            name,
            arguments: arguments.split_whitespace().map(parse_argument).collect(),
            answer: match result.trim() {
                "" => Answer::Value,
                "text" => Answer::Text,
                "ready" => Answer::Ready(None),
                "descriptor" => Answer::Descriptor,
                other => {
                    let limit = other.strip_prefix("ready:").and_then(|n| n.parse().ok());
                    let limit = limit.unwrap_or_else(|| panic!("unknown result {other} of {name}"));
                    Answer::Ready(Some(Duration::from_millis(limit)))
                }
            },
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
        Some(("source", rest)) => Argument::Source(size(rest)),
        Some(("target", rest)) => Argument::Target(size(rest)),
        _ => panic!("unknown argument kind {text}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_entry_is_understood() {
        for list in [
            include_str!("Libraries/Sdl2/Bridge.def"),
            include_str!("Frameworks/Bragi/Bridge.def"),
            include_str!("Frameworks/AppKit/Bridge.def"),
        ] {
            let functions: Vec<Function> = functions(list).collect();
            assert_eq!(functions.len(), list.matches("\nBRIDGED(").count());
            for function in &functions {
                assert!(function.arguments.len() <= MAX_ARGUMENTS, "{function:?}");
            }
        }
    }

    #[test]
    fn sizes_can_depend_on_an_argument() {
        let list = "BRIDGED(peep, \"output:56*1 value -> text\")";
        let peep = functions(list).next().expect("one entry");
        let size = Size {
            unit: 56,
            times: Some(1),
        };
        assert_eq!(peep.arguments, [Argument::Output(size), Argument::Value]);
        assert_eq!(peep.answer, Answer::Text);
    }

    #[test]
    fn waits_can_have_a_limit() {
        let list = "BRIDGED(a, \"-> ready\")\nBRIDGED(b, \"value -> ready:1000\")";
        let answers: Vec<Answer> = functions(list).map(|function| function.answer).collect();
        let second = Duration::from_secs(1);
        assert_eq!(answers, [Answer::Ready(None), Answer::Ready(Some(second))]);
    }
}
