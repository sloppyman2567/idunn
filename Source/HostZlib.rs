//! Calls from the guest's zlib (`Source/Libraries/Zlib/`) to the host's.
//!
//! The guest traps with `svc #0x4f`, a function number from
//! `Source/Libraries/Zlib/Calls.def` in x16 and arguments from x0 on. The result comes back
//! in x0, and a second one in x1. A compression stream lives here, and the guest
//! knows only its number. Its data is copied in and out, so the host's zlib
//! never sees a guest address.

use std::collections::HashMap;
use std::ffi::{CStr, c_char, c_int, c_long, c_uint, c_ulong, c_void};
use std::ptr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use crate::host_library::{BridgeError, HostLibrary};
use crate::machine::{Guest, lock};

pub const SVC_IMMEDIATE: u16 = 0x4f;
const LIBRARY: &str = "zlib";
const LIBRARY_FILE: &CStr = c"libz.so.1";

const Z_NO_FLUSH: c_int = 0;
const Z_FINISH: c_int = 4;
const Z_BLOCK: c_int = 5;
const Z_TREES: c_int = 6;
const Z_OK: c_int = 0;
const Z_STREAM_ERROR: c_int = -2;
const Z_BUF_ERROR: c_int = -5;

/// How much input is copied at a time. A program can offer all of its input
/// with every call and take little output.
const INPUT_PART: usize = 1 << 16;
/// The most output of one step. Its memory is not touched before it is used.
const OUTPUT_PART: usize = 1 << 24;
/// The largest dictionary: the size of the window.
const WINDOW: usize = 1 << 15;
/// Room for a message with its NUL in the guest.
const MESSAGE_SIZE: usize = 64;

/// `z_stream`, which has the same layout on macOS and 64-bit Linux.
#[repr(C)]
#[derive(Clone, Copy)]
struct ZStream {
    next_in: *const u8,
    avail_in: c_uint,
    total_in: c_ulong,
    next_out: *mut u8,
    avail_out: c_uint,
    total_out: c_ulong,
    message: *const c_char,
    state: *mut c_void,
    allocate: *const c_void,
    free: *const c_void,
    opaque: *const c_void,
    data_type: c_int,
    adler: c_ulong,
    reserved: c_ulong,
}

const EMPTY: ZStream = ZStream {
    next_in: ptr::null(),
    avail_in: 0,
    total_in: 0,
    next_out: ptr::null_mut(),
    avail_out: 0,
    total_out: 0,
    message: ptr::null(),
    state: ptr::null_mut(),
    allocate: ptr::null(),
    free: ptr::null(),
    opaque: ptr::null(),
    data_type: 2, // unknown
    adler: 0,
    reserved: 0,
};
const STREAM_SIZE: usize = size_of::<ZStream>();
const _: () = assert!(STREAM_SIZE == 112);

/// A guest's `z_stream` as words: some fields share one.
struct GuestStream {
    address: u64,
    words: [u64; STREAM_SIZE / 8],
}

impl GuestStream {
    const NEXT_IN: usize = 0;
    const AVAIL_IN: usize = 1;
    const TOTAL_IN: usize = 2;
    const NEXT_OUT: usize = 3;
    const AVAIL_OUT: usize = 4;
    const TOTAL_OUT: usize = 5;
    const MESSAGE: usize = 6;
    const DATA_TYPE: usize = 11;
    const ADLER: usize = 12;

    fn read(cpu: &Guest, address: u64) -> Option<Self> {
        let mut bytes = [0; STREAM_SIZE];
        cpu.read(address, &mut bytes).then(|| {
            let mut words = [0; STREAM_SIZE / 8];
            for (word, bytes) in words.iter_mut().zip(bytes.chunks_exact(8)) {
                *word = u64::from_le_bytes(bytes.try_into().expect("8 bytes"));
            }
            Self { address, words }
        })
    }

    fn write(&self, cpu: &Guest) -> bool {
        let bytes: Vec<u8> = self
            .words
            .iter()
            .flat_map(|word| word.to_le_bytes())
            .collect();
        cpu.write(self.address, &bytes)
    }

    /// The lower half of a word. The upper one is padding.
    fn int(&self, index: usize) -> u32 {
        self.words[index] as u32
    }

    /// `count` bytes at the pointer `next` were used.
    fn advance(&mut self, next: usize, count: usize) {
        self.words[next] += count as u64;
        self.words[next + 1] -= count as u64;
    }
}

struct Stream {
    // zlib keeps the address.
    host: Box<ZStream>,
    is_deflate: bool,
}

// SAFETY: zlib's streams can move between threads, and a lock lets only one
// thread at a time use each.
unsafe impl Send for Stream {}

macro_rules! host_functions {
    ($($name:ident: fn($($argument:ty),*) -> $result:ty;)*) => {
        #[allow(non_snake_case)]
        struct Functions {
            $($name: unsafe extern "C" fn($($argument),*) -> $result,)*
        }

        impl Functions {
            fn load(library: &HostLibrary) -> Result<Self, BridgeError> {
                Ok(Self {
                    $($name: {
                        let address = library.find(stringify!($name));
                        if address.is_null() {
                            return Err(BridgeError::FunctionMissing {
                                library: LIBRARY,
                                function: stringify!($name),
                            });
                        }
                        // SAFETY: zlib.h declares the function like this.
                        unsafe {
                            std::mem::transmute::<
                                *mut c_void,
                                unsafe extern "C" fn($($argument),*) -> $result,
                            >(address)
                        }
                    },)*
                })
            }
        }
    };
}

type Strm = *mut ZStream;
host_functions! {
    zlibVersion: fn() -> *const c_char;
    deflateInit2_: fn(Strm, c_int, c_int, c_int, c_int, c_int, *const c_char, c_int) -> c_int;
    inflateInit2_: fn(Strm, c_int, *const c_char, c_int) -> c_int;
    deflateEnd: fn(Strm) -> c_int;
    inflateEnd: fn(Strm) -> c_int;
    deflate: fn(Strm, c_int) -> c_int;
    inflate: fn(Strm, c_int) -> c_int;
    deflateCopy: fn(Strm, Strm) -> c_int;
    inflateCopy: fn(Strm, Strm) -> c_int;
    deflateReset: fn(Strm) -> c_int;
    inflateReset: fn(Strm) -> c_int;
    deflateResetKeep: fn(Strm) -> c_int;
    inflateResetKeep: fn(Strm) -> c_int;
    inflateReset2: fn(Strm, c_int) -> c_int;
    deflateParams: fn(Strm, c_int, c_int) -> c_int;
    deflateTune: fn(Strm, c_int, c_int, c_int, c_int) -> c_int;
    deflateSetDictionary: fn(Strm, *const u8, c_uint) -> c_int;
    inflateSetDictionary: fn(Strm, *const u8, c_uint) -> c_int;
    deflateGetDictionary: fn(Strm, *mut u8, *mut c_uint) -> c_int;
    inflateGetDictionary: fn(Strm, *mut u8, *mut c_uint) -> c_int;
    deflatePrime: fn(Strm, c_int, c_int) -> c_int;
    inflatePrime: fn(Strm, c_int, c_int) -> c_int;
    deflatePending: fn(Strm, *mut c_uint, *mut c_int) -> c_int;
    deflateBound: fn(Strm, c_ulong) -> c_ulong;
    inflateSync: fn(Strm) -> c_int;
    inflateMark: fn(Strm) -> c_long;
    crc32: fn(c_ulong, *const u8, c_uint) -> c_ulong;
    adler32: fn(c_ulong, *const u8, c_uint) -> c_ulong;
}

/// Decompress data without a header or checksum that gives exactly `size` bytes.
pub fn inflate_raw(input: &[u8], size: usize) -> Option<Vec<u8>> {
    const RAW: c_int = -15;
    let library = HostLibrary::open(LIBRARY, LIBRARY_FILE).ok()?;
    let z = Functions::load(&library).ok()?;
    let mut output = vec![0; size];
    let mut stream = ZStream {
        next_in: input.as_ptr(),
        avail_in: input.len().try_into().ok()?,
        next_out: output.as_mut_ptr(),
        avail_out: size.try_into().ok()?,
        ..EMPTY
    };
    // SAFETY: the stream has the buffers with their sizes, and ends here.
    unsafe {
        let version = (z.zlibVersion)();
        if (z.inflateInit2_)(&mut stream, RAW, version, size_of::<ZStream>() as c_int) != Z_OK {
            return None;
        }
        (z.inflate)(&mut stream, Z_FINISH);
        (z.inflateEnd)(&mut stream);
    }
    (stream.avail_out == 0).then_some(output)
}

/// The entries of `Calls.def`, in its order.
const CALLS: [&str; 19] = [
    "deflate_init",
    "inflate_init",
    "end",
    "run",
    "copy",
    "reset",
    "reset_keep",
    "inflate_reset",
    "parameters",
    "tune",
    "set_dictionary",
    "get_dictionary",
    "prime",
    "pending",
    "bound",
    "sync",
    "mark",
    "crc32",
    "adler32",
];

pub struct HostZlib {
    zlib: Functions,
    streams: Mutex<HashMap<u64, Arc<Mutex<Stream>>>>,
    next: AtomicU64,
}

impl HostZlib {
    pub fn open() -> Result<Self, BridgeError> {
        let library = HostLibrary::open(LIBRARY, LIBRARY_FILE)?;
        Ok(Self {
            zlib: Functions::load(&library)?,
            streams: Mutex::default(),
            next: AtomicU64::new(1),
        })
    }

    /// Returns the new x0 and x1. In calls about a stream, x0 is its number. A
    /// reset returns the new checksum in x1.
    pub fn call(&self, cpu: &Guest, number: u64) -> Result<(u64, u64), BridgeError> {
        let name = usize::try_from(number)
            .ok()
            .and_then(|index| CALLS.get(index).copied())
            .ok_or(BridgeError::UnknownFunction {
                library: LIBRARY,
                number,
            })?;
        let int = |register: u32| cpu.x(register) as c_int;
        let code = |code: c_int| Ok((code as u64, 0));
        let bad_pointer = |address| BridgeError::BadPointer {
            function: name,
            address,
        };
        let z = &self.zlib;
        // SAFETY: this is for every call of zlib below. Streams were initialized
        // for their kind and are locked, and buffers have the sizes passed.
        match name {
            "deflate_init" => {
                return Ok(self.add(true, |host| unsafe {
                    let version = (z.zlibVersion)();
                    let size = STREAM_SIZE as c_int;
                    let (level, method, window) = (int(0), int(1), int(2));
                    (z.deflateInit2_)(host, level, method, window, int(3), int(4), version, size)
                }));
            }
            "inflate_init" => {
                return Ok(self.add(false, |host| unsafe {
                    (z.inflateInit2_)(host, int(0), (z.zlibVersion)(), STREAM_SIZE as c_int)
                }));
            }
            "crc32" | "adler32" => {
                let function = if name == "crc32" { z.crc32 } else { z.adler32 };
                return self.checksum(cpu, function).map_err(bad_pointer);
            }
            _ => {}
        }

        let id = cpu.x(0);
        let stream = lock(&self.streams).get(&id).cloned();
        let Some(stream) = stream else {
            return code(Z_STREAM_ERROR);
        };
        let mut stream = lock(&stream);
        let is_deflate = stream.is_deflate;
        let host: Strm = &mut *stream.host;
        code(match name {
            "end" => {
                lock(&self.streams).remove(&id);
                unsafe { self.end(host, is_deflate) }
            }
            "run" => {
                return self
                    .run(cpu, &mut stream, int(2))
                    .map(|code| (code as u64, 0))
                    .map_err(bad_pointer);
            }
            "copy" => {
                return Ok(self.add(is_deflate, |copy| unsafe {
                    match is_deflate {
                        true => (z.deflateCopy)(copy, host),
                        false => (z.inflateCopy)(copy, host),
                    }
                }));
            }
            "reset" | "reset_keep" => {
                let reset = match (is_deflate, name == "reset") {
                    (true, true) => z.deflateReset,
                    (true, false) => z.deflateResetKeep,
                    (false, true) => z.inflateReset,
                    (false, false) => z.inflateResetKeep,
                };
                let result = unsafe { reset(host) };
                return Ok((result as u64, stream.host.adler));
            }
            "inflate_reset" if !is_deflate => {
                let result = unsafe { (z.inflateReset2)(host, int(1)) };
                return Ok((result as u64, stream.host.adler));
            }
            "tune" if is_deflate => unsafe {
                (z.deflateTune)(host, int(1), int(2), int(3), int(4))
            },
            "set_dictionary" => {
                let mut bytes = vec![0; cpu.x(2) as u32 as usize];
                if !bytes.is_empty() && !cpu.read(cpu.x(1), &mut bytes) {
                    return Err(bad_pointer(cpu.x(1)));
                }
                let set = if is_deflate {
                    z.deflateSetDictionary
                } else {
                    z.inflateSetDictionary
                };
                let mut guest = GuestStream::read(cpu, cpu.x(3)).ok_or(bad_pointer(cpu.x(3)))?;
                // For deflate, a dictionary counts as input.
                stream.host.total_in = guest.words[GuestStream::TOTAL_IN];
                let host: Strm = &mut *stream.host;
                let result = unsafe { set(host, bytes.as_ptr(), bytes.len() as c_uint) };
                if result == Z_OK {
                    guest.words[GuestStream::TOTAL_IN] = stream.host.total_in;
                    guest.words[GuestStream::ADLER] = stream.host.adler;
                    if !guest.write(cpu) {
                        return Err(bad_pointer(guest.address));
                    }
                }
                result
            }
            "get_dictionary" => {
                let mut bytes = vec![0; WINDOW];
                let mut size = 0;
                let get = if is_deflate {
                    z.deflateGetDictionary
                } else {
                    z.inflateGetDictionary
                };
                let result = unsafe { get(host, bytes.as_mut_ptr(), &mut size) };
                let address = cpu.x(1);
                if address != 0 && size != 0 && !cpu.write(address, &bytes[..size as usize]) {
                    return Err(bad_pointer(address));
                }
                return Ok((result as u64, size.into()));
            }
            "prime" => {
                let prime = if is_deflate {
                    z.deflatePrime
                } else {
                    z.inflatePrime
                };
                unsafe { prime(host, int(1), int(2)) }
            }
            // Both numbers are small: bytes in the lower half, then bits.
            "pending" if is_deflate => {
                let (mut bytes, mut bits) = (0, 0);
                let result = unsafe { (z.deflatePending)(host, &mut bytes, &mut bits) };
                return Ok((result as u64, u64::from(bytes) | (bits as u64) << 32));
            }
            "bound" if is_deflate => {
                return Ok((unsafe { (z.deflateBound)(host, cpu.x(1)) }, 0));
            }
            "mark" if !is_deflate => return Ok((unsafe { (z.inflateMark)(host) } as u64, 0)),
            "parameters" | "sync" => {
                return self
                    .step(cpu, &mut stream, name == "parameters")
                    .map(|code| (code as u64, 0))
                    .map_err(bad_pointer);
            }
            _ => Z_STREAM_ERROR,
        })
    }

    /// Keep a stream that `start` initializes. Returns its result and, if that
    /// is Z_OK, the number of the stream.
    fn add(&self, is_deflate: bool, start: impl FnOnce(Strm) -> c_int) -> (u64, u64) {
        let mut host = Box::new(EMPTY);
        let result = start(&mut *host);
        if result != Z_OK {
            return (result as u64, 0);
        }
        let id = self.next.fetch_add(1, Ordering::Relaxed);
        let stream = Stream { host, is_deflate };
        lock(&self.streams).insert(id, Arc::new(Mutex::new(stream)));
        (0, id)
    }

    /// # Safety
    /// The stream must have been initialized for its kind.
    unsafe fn end(&self, host: Strm, is_deflate: bool) -> c_int {
        unsafe {
            match is_deflate {
                true => (self.zlib.deflateEnd)(host),
                false => (self.zlib.inflateEnd)(host),
            }
        }
    }

    /// x0 is the value so far, x1 and x2 are the data.
    fn checksum(
        &self,
        cpu: &Guest,
        function: unsafe extern "C" fn(c_ulong, *const u8, c_uint) -> c_ulong,
    ) -> Result<(u64, u64), u64> {
        let (mut value, address, size) = (cpu.x(0), cpu.x(1), cpu.x(2));
        let mut part = vec![0; size.min(INPUT_PART as u64) as usize];
        let mut done = 0;
        while done < size {
            let count = (size - done).min(part.len() as u64) as usize;
            let at = address.wrapping_add(done);
            if !cpu.read(at, &mut part[..count]) {
                return Err(at);
            }
            // SAFETY: `part` has `count` bytes.
            value = unsafe { function(value, part.as_ptr(), count as c_uint) };
            done += count as u64;
        }
        Ok((value, 0))
    }

    /// `deflate` or `inflate` with the guest's stream in x1, in as many steps as
    /// the data needs. A bad address is the error.
    fn run(&self, cpu: &Guest, stream: &mut Stream, flush: c_int) -> Result<c_int, u64> {
        let mut guest = GuestStream::read(cpu, cpu.x(1)).ok_or(cpu.x(1))?;
        let no_input = guest.words[GuestStream::NEXT_IN] == 0;
        if guest.words[GuestStream::NEXT_OUT] == 0
            || no_input && guest.int(GuestStream::AVAIL_IN) != 0
        {
            return Ok(Z_STREAM_ERROR);
        }
        // These stop in the middle of the input, so they get all of it at once.
        let stops = !stream.is_deflate && matches!(flush, Z_BLOCK | Z_TREES);
        let function = if stream.is_deflate {
            self.zlib.deflate
        } else {
            self.zlib.inflate
        };
        let mut is_first = true;
        let code = loop {
            let offered = guest.int(GuestStream::AVAIL_IN) as usize;
            let count = if stops {
                offered
            } else {
                offered.min(INPUT_PART)
            };
            // Only the last part of the input ends the block or the stream.
            let flush = if count == offered { flush } else { Z_NO_FLUSH };
            let step = exchange(cpu, stream, &mut guest, count, |host| {
                // SAFETY: the stream was initialized for this function, and
                // `exchange` gives it buffers.
                unsafe { function(host, flush) }
            })?;
            if step.code == Z_BUF_ERROR && !is_first {
                break Z_OK; // the steps before it did something
            }
            if step.code != Z_OK || stops {
                break step.code;
            }
            is_first = false;
            let input_left = guest.int(GuestStream::AVAIL_IN) != 0;
            let output_left = guest.int(GuestStream::AVAIL_OUT) != 0;
            if !output_left || !(input_left || step.filled) {
                break Z_OK;
            }
        };
        finish(cpu, stream, &mut guest)?;
        // inflate promises Z_FINISH only if it reaches the end.
        let unfinished = !stream.is_deflate && flush == Z_FINISH && code == Z_OK;
        Ok(if unfinished { Z_BUF_ERROR } else { code })
    }

    /// The other calls that use the buffers of the guest's stream in x1:
    /// `deflateParams`, with the level and strategy in x2 and x3, and
    /// `inflateSync`.
    fn step(&self, cpu: &Guest, stream: &mut Stream, parameters: bool) -> Result<c_int, u64> {
        if stream.is_deflate != parameters {
            return Ok(Z_STREAM_ERROR);
        }
        let mut guest = GuestStream::read(cpu, cpu.x(1)).ok_or(cpu.x(1))?;
        let count = guest.int(GuestStream::AVAIL_IN) as usize;
        let step = exchange(cpu, stream, &mut guest, count, |host| {
            // SAFETY: as in `run`.
            unsafe {
                match parameters {
                    true => (self.zlib.deflateParams)(host, cpu.x(2) as c_int, cpu.x(3) as c_int),
                    false => (self.zlib.inflateSync)(host),
                }
            }
        })?;
        finish(cpu, stream, &mut guest)?;
        Ok(step.code)
    }
}

impl Drop for HostZlib {
    fn drop(&mut self) {
        for stream in lock(&self.streams).values() {
            let mut stream = lock(stream);
            let is_deflate = stream.is_deflate;
            // SAFETY: a stream in the table has not ended yet.
            unsafe { self.end(&mut *stream.host, is_deflate) };
        }
    }
}

struct Step {
    code: c_int,
    /// The output of this step is full, so there may be more.
    filled: bool,
}

/// Call zlib with copies of the guest's buffers, at most `count` bytes of input.
fn exchange(
    cpu: &Guest,
    stream: &mut Stream,
    guest: &mut GuestStream,
    count: usize,
    call: impl FnOnce(Strm) -> c_int,
) -> Result<Step, u64> {
    let mut input = vec![0; count.max(1)];
    let from = guest.words[GuestStream::NEXT_IN];
    if count != 0 && !cpu.read(from, &mut input[..count]) {
        return Err(from);
    }
    let room = (guest.int(GuestStream::AVAIL_OUT) as usize).min(OUTPUT_PART);
    let mut output: Vec<u8> = Vec::with_capacity(room.max(1));
    let host = &mut *stream.host;
    host.next_in = input.as_ptr();
    host.avail_in = count as c_uint;
    host.next_out = output.as_mut_ptr();
    host.avail_out = room as c_uint;
    // Programs may change these between two calls.
    host.total_in = guest.words[GuestStream::TOTAL_IN];
    host.total_out = guest.words[GuestStream::TOTAL_OUT];
    host.data_type = guest.int(GuestStream::DATA_TYPE) as c_int;
    let code = call(host);
    let made = room - host.avail_out as usize;
    // SAFETY: zlib wrote this many bytes.
    unsafe { output.set_len(made) };
    let to = guest.words[GuestStream::NEXT_OUT];
    if made != 0 && !cpu.write(to, &output) {
        return Err(to);
    }
    guest.advance(GuestStream::NEXT_IN, count - host.avail_in as usize);
    guest.advance(GuestStream::NEXT_OUT, made);
    guest.words[GuestStream::TOTAL_IN] = host.total_in;
    guest.words[GuestStream::TOTAL_OUT] = host.total_out;
    guest.words[GuestStream::DATA_TYPE] = u64::from(host.data_type as u32);
    let filled = made == room;
    // The buffers end here.
    host.next_in = ptr::null();
    host.avail_in = 0;
    host.next_out = ptr::null_mut();
    host.avail_out = 0;
    Ok(Step { code, filled })
}

/// Write the guest's stream back, and a message to the room in x4.
fn finish(cpu: &Guest, stream: &Stream, guest: &mut GuestStream) -> Result<(), u64> {
    let host = &stream.host;
    guest.words[GuestStream::ADLER] = host.adler;
    guest.words[GuestStream::MESSAGE] = 0;
    if !host.message.is_null() {
        // SAFETY: zlib's messages are constant C strings.
        let text = unsafe { CStr::from_ptr(host.message) }.to_bytes();
        let mut text = text[..text.len().min(MESSAGE_SIZE - 1)].to_vec();
        text.push(0);
        let room = cpu.x(4);
        if !cpu.write(room, &text) {
            return Err(room);
        }
        guest.words[GuestStream::MESSAGE] = room;
    }
    if guest.write(cpu) {
        Ok(())
    } else {
        Err(guest.address)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn has_the_order_of_the_guests_list() {
        let list = include_str!("Libraries/Zlib/Calls.def");
        let guest = list
            .lines()
            .filter_map(|line| line.strip_prefix("CALL(")?.strip_suffix(')'));
        assert!(guest.eq(CALLS));
    }

    #[test]
    fn the_host_has_every_function() {
        match HostZlib::open() {
            Err(error @ BridgeError::LibraryMissing { .. }) => eprintln!("skipped: {error}"),
            result => assert!(result.is_ok()),
        }
    }
}
